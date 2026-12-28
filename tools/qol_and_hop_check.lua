-- ============================================================
-- HellBox 经典 QoL / Bug 修复 / 跨模块联动回归测试
-- 用法：luajit.exe tools/qol_and_hop_check.lua
--
-- 覆盖高风险共享 Hook 契约，防止以后改新功能顺手弄坏老功能：
--   1. noslide × 单发换弹自动装填（constitution.lua）跨模块交互
--   2. strat_nostep（战备输入最后一下 0.2s 防迈步）
--   3. 复活防卡死（rpc_on_respawn 竞态 + 3 档渐进落点兜底）
--   4. hellbox_jump_fix（分屏 + 大体型跳包 can_jump 兼容）
--   5. hellbox_seat_exit_fix（斜坡下车防穿地，同时保留悬崖地形杀）
--   6. hellbox_pod_exit_fix（飞船出发舱出舱卡死超时收尾）
-- ============================================================

local function read_all(path)
	local f = assert(io.open(path, "rb"), "missing file: " .. path)
	local s = f:read("*a")
	f:close()
	return s
end

local function vec3(x, y, z)
	return { x = x or 0, y = y or 0, z = z or 0 }
end

local Vector3Mock = setmetatable({
	zero = function() return vec3(0, 0, 0) end,
	length_squared = function(v) return (v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2 end,
	length = function(v) return math.sqrt((v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2) end,
	normalize = function(v)
		local l = math.sqrt((v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2)
		if l < 1e-6 then return vec3(0, 0, 0) end
		return vec3(v.x / l, v.y / l, v.z / l)
	end,
}, {
	__call = function(_, x, y, z) return vec3(x, y, z) end,
})

local function make_v3_mt(v)
	return setmetatable(v, {
		__add = function(a, b) return make_v3_mt(vec3(a.x + b.x, a.y + b.y, a.z + b.z)) end,
		__sub = function(a, b) return make_v3_mt(vec3(a.x - b.x, a.y - b.y, a.z - b.z)) end,
		__mul = function(a, b)
			if type(b) == "number" then return make_v3_mt(vec3(a.x * b, a.y * b, a.z * b)) end
			return make_v3_mt(vec3(b.x * a, b.y * a, b.z * a))
		end,
	})
end
Vector3Mock = setmetatable({
	zero = function() return make_v3_mt(vec3(0, 0, 0)) end,
	down = function() return make_v3_mt(vec3(0, 0, -1)) end,
	length_squared = function(v) return (v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2 end,
	length = function(v) return math.sqrt((v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2) end,
	normalize = function(v)
		local l = math.sqrt((v.x or 0)^2 + (v.y or 0)^2 + (v.z or 0)^2)
		if l < 1e-6 then return make_v3_mt(vec3(0, 0, 0)) end
		return make_v3_mt(vec3(v.x / l, v.y / l, v.z / l))
	end,
}, {
	__call = function(_, x, y, z) return make_v3_mt(vec3(x, y, z)) end,
})

-- 隔离环境变量，避免读取宿主机的 %APPDATA%/.../options.txt
local orig_getenv = os.getenv
os.getenv = function() return nil end

-- ============================================================
-- 1 & 2 & 3: hellbox_qol.lua + hellbox_hop.lua 联动测试
-- ============================================================
do
	local fake_time = 10.0
	Application = { time_since_launch = function() return fake_time end }
	KEYBOARD_MOUSE_PAD_NUMBER = 0
	HellBoxAlive = { off = function() return false end }
	WorldManager = { update = function() end }
	Vector3 = Vector3Mock
	Vector3Aux = {
		unbox = function(v) return v end,
		box = function(dst, v) dst[1], dst[2], dst[3] = v.x, v.y, v.z; return dst end,
	}

	local cmds = {}
	local substate_changes = {}
	local u_self = {
		_alive = true,
		_pos = Vector3(1, 2, 0),
		_health = { is_dead = false, hitpoints = 100, constitution = 0 },
		comps = {
			inventory = { current_weapon = nil },
			character = { current_state = { name = "CharacterStateSprint" } },
		},
	}
	local u_mate = {
		_alive = true,
		_pos = Vector3(12, 24, 0.1),
		_health = { is_dead = false, hitpoints = 100, constitution = 0 },
		comps = { inventory = { current_weapon = nil } },
	}
	local u_dead = {
		_alive = true,
		_pos = Vector3(60, 60, 1.55),
		_health = { is_dead = true, hitpoints = 0, constitution = 0 },
		_inv = { stratagems = { "reinforce" } },
	}
	local wep_bolt = {
		_alive = true,
		unit_path = "equipment/wep_bolt_action_01",
		comps = { equipment = { wielder = u_self, wielded = true } },
		weapon_state = {
			rounds = 4, magazine_capacity = 5, num_mags = 10,
			reloadable = true, is_reloading = false, reload_abort = false,
			attributes = { add_single_rounds = true },
		},
	}
	local wep_sg8 = {
		_alive = true,
		unit_path = "equipment/wep_shotgun_02",
		comps = { equipment = { wielder = u_self, wielded = true } },
		weapon_state = {
			rounds = 5, magazine_capacity = 6, num_mags = 10,
			reloadable = true, is_reloading = false, reload_abort = false,
			attributes = { add_single_rounds = true },
		},
	}
	u_self.comps.inventory.current_weapon = wep_bolt

	Unit = {
		alive = function(u) return type(u) == "table" and u._alive == true end,
		get_data = function(u, k) return type(u) == "table" and u[k] or nil end,
		world_position = function(u) return u._pos end,
	}
	EntityAux = {
		owned = function(u) return u == u_self end,
		has_component = function(u, c) return u == u_self and c == "input" end,
		state = function(u, c)
			if c == "health" then return u._health end
			return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil
		end,
		state_master = function(u, c)
			if c == "inventory" and u._inv then return u._inv end
			return type(u) == "table" and type(u.comps) == "table" and u.comps[c] or nil
		end,
		state_master_interface = function(u, c)
			return c == "weapon" and type(u) == "table" and u.weapon_state or nil
		end,
		queue_command_master = function(u, comp, cmd, val)
			cmds[#cmds + 1] = { u = u, comp = comp, cmd = cmd, val = val }
		end,
	}

	CharacterStateSprint = { name = "CharacterStateSprint" }
	CharacterStateIdle = { name = "CharacterStateIdle" }
	CharacterStateStratagems = { name = "CharacterStateStratagems", on_enter = function() end, on_exit = function() end }
	CharacterStateStratagemsThrow = { name = "CharacterStateStratagemsThrow" }
	CharacterSubstateIdle = { name = "CharacterSubstateIdle" }
	CharacterSubstateWalk = { name = "CharacterSubstateWalk" }
	CharacterSubstateJog = { name = "CharacterSubstateJog" }
	CharacterSubstateMachine = {
		change_state = function(u, data, next_sub)
			substate_changes[#substate_changes + 1] = next_sub
			data.state.current_substate = next_sub
		end,
	}
	local sprint_update_called = 0
	CharacterSubstateSprint = {
		name = "CharacterSubstateSprint",
		on_enter = function(u, data)
			EntityAux.queue_command_master(u, "mover", "lock_direction", true)
			EntityAux.queue_command_master(u, "mover", "constant_movement", true)
		end,
		update = function(u, data, dt)
			sprint_update_called = sprint_update_called + 1
		end,
	}
	local reload_saw_sprint = false
	CharacterStateReload = {
		name = "CharacterStateReload",
		on_enter = function() end,
		update = function(u, data, dt)
			reload_saw_sprint = (data and data.state and data.state.input and data.state.input.sprint == true) or false
		end,
		on_exit = function() end,
	}
	local saw_reload_input = false
	CharacterStateMachine = {
		update = function(u, data, dt)
			saw_reload_input = (data and data.state and data.state.input and data.state.input.reload == true) or false
		end,
	}

	StateGame = {
		rpc_on_respawn = function(self, sender, pos, owner, strat_unit, indices)
			for _, p in ipairs(self.players) do
				if p.player_go:owned() and p.has_sent_respawn_request then
					p.spawn_timer = 3
				end
			end
		end,
		on_entity_spawn_inside_screen_failed = function(self, param)
			for i, p in ipairs(self.players) do
				if i == param.player_index then p.spawn_timer = 0.1 end
			end
		end,
		on_entity_spawned = function() end,
		spawn_local_player = function(self, pos, player_index, pad_number)
			self.num_respawning_players = (self.num_respawning_players or 0) + 1
			self.mission_manager:set_respawning_players(self.num_respawning_players)
			self.spawn_manager:queue_spawn("characters/helldiver_private_01/helldiver_private_01", pos, nil, self, { player_index = player_index, pad_number = pad_number }, nil, true)
		end,
	}

	local fake_game = {
		num_respawning_players = 0,
		mission_manager = { set_respawning_players = function(self, n) self._last = n end },
		entity_manager = { get_slave_entities = function(_, k) if k == "character" then return { [u_mate] = true, [u_dead] = true } end return {} end },
		spawn_manager = {
			queued_spawns = {},
			queue_spawn = function(self, up, qp, qrot, cb, param, setup, keep_in, mig, cf, perf_ov)
				local po = perf_ov or true
				self.queued_spawns[#self.queued_spawns + 1] = {
					unit_path = up, spawn_pos = qp, callback_object = cb, callback_param = param,
					keep_inside_screen = keep_in, perform_overlap = po, overlap_callback = function() end,
				}
			end,
		},
		players = {
			{
				pad_number = 0, is_respawning = false, has_sent_respawn_request = false,
				player_go = {
					exists = function() return true end,
					owned = function() return true end,
					get = function(_, k)
						if k == "index" then return 1 end
						if k == "has_extracted" then return false end
						if k == "avatar_unit" then return u_self end
						return nil
					end,
				},
			},
		},
	}
	Boot = { state_machine = { current_state_name = "game", state = fake_game } }

	-- 加载真实 hellbox_qol.lua 与 hellbox_hop.lua
	local qol_src = read_all("mod/src/hellbox_qol.lua"):gsub('"@HELLBOX_OPTIONS@"', '{ noslide = true, strat_nostep = true, spawn_inside = false }', 1)
	assert(loadstring(qol_src, "mod/src/hellbox_qol.lua"))()
	local hop_src = read_all("mod/src/hellbox_hop.lua"):gsub('"@HELLBOX_HOP@"', '{ bolt_reload = "1", long_text = "0" }', 1)
	assert(loadstring(hop_src, "mod/src/hellbox_hop.lua"))()
	HellBoxHop.config.bolt_reload = "1"

	-- [1] 联动测试：单发自动装填（冲刺态建构/制裁者）+ noslide 松键即停不回弹
	local inp_sprint = { fire = false, fire_auto = false, reload = false, sprint = true, movement = Vector3(1, 0, 0) }
	CharacterStateMachine.update(u_self, { state = { current_weapon = wep_bolt, current_state = CharacterStateSprint, input = inp_sprint, seated = false } }, 0.016)
	assert(saw_reload_input == true and inp_sprint.reload == false, "M2016 must auto-reload during sprint and restore input.reload")

	u_self.comps.inventory.current_weapon = wep_sg8
	CharacterStateMachine.update(u_self, { state = { current_weapon = wep_sg8, current_state = CharacterStateSprint, input = inp_sprint, seated = false } }, 0.016)
	assert(saw_reload_input == true and inp_sprint.reload == false, "SG-8 must auto-reload during sprint and restore input.reload")

	-- 紧接着进入 CharacterStateReload 且玩家松开方向键 -> noslide 立即停下且退出不反手恢复常移
	local ms = { lock_direction = true, constant_movement = true }
	local rdata = { state = { current_state = CharacterStateReload, current_substate = CharacterSubstateSprint, sprint_state = "sprint", wanted_move_speed = 7.0, mover_state = ms, input = { movement = Vector3(0, 0, 0) } } }
	cmds, substate_changes = {}, {}
	CharacterStateReload.on_enter(u_self, rdata)
	assert(ms.lock_direction == false and ms.constant_movement == false, "noslide must clear mover lock/constant_movement on enter")
	assert(rdata.state.current_substate == CharacterSubstateIdle and rdata.state.wanted_move_speed == 0, "noslide must stop sprint coasting when movement released")
	cmds = {}
	CharacterStateReload.on_exit(u_self, rdata, CharacterStateSprint)
	assert(#cmds == 0, "noslide must NOT re-enable constant_movement on exit after sprint was stopped")

	-- [1b] 实锤回归（023541/023736）：按住 瞄准(RMB)+Shift+移动 换弹时，必须屏蔽 input.sprint 阻止原版反复切入 CharacterSubstateSprint，
	--      并立即中止冲刺子状态不跑 update_sprint/sprint_stop，调用完必须还原 input.sprint！
	local aim_inp = { sprint = true, movement = Vector3(1, 0, 0), aim = Vector3(0, 1, 0) }
	local aim_rdata = {
		settings = { character_info = { move_speed_aim = 1.4, move_speed_jog = 3.5 } },
		state = {
			current_state = CharacterStateReload,
			current_substate = CharacterSubstateSprint,
			sprint_state = "sprint_in",
			wanted_move_speed = 7.0,
			mover_state = { lock_direction = true, constant_movement = true },
			input = aim_inp,
		},
	}
	reload_saw_sprint = true
	CharacterStateReload.update(u_self, aim_rdata, 0.016)
	assert(reload_saw_sprint == false and aim_inp.sprint == true,
		"noslide must hide input.sprint from CharacterStateReload.update while aiming and restore it afterwards")
	assert(aim_rdata.state.current_substate == CharacterSubstateWalk and aim_rdata.state.sprint_state == "done" and aim_rdata.state.wanted_move_speed == 1.4,
		"noslide must abort CharacterSubstateSprint into Walk when aiming during reload")

	aim_rdata.state.current_substate = CharacterSubstateSprint
	aim_rdata.state.sprint_state = "sprint"
	sprint_update_called = 0
	CharacterSubstateSprint.update(u_self, aim_rdata, 0.016)
	assert(sprint_update_called == 0 and aim_rdata.state.current_substate == CharacterSubstateWalk,
		"CharacterSubstateSprint.update must abort before vanilla sprint_stop when aiming during reload")

	-- [1c] 换弹中无瞄准进入 sprint_out 惯性滑行时，立即截断切回 Jog 不再滑行 0.11s
	local jog_rdata = {
		settings = { character_info = { move_speed_aim = 1.4, move_speed_jog = 3.5 } },
		state = {
			current_state = CharacterStateReload,
			current_substate = CharacterSubstateSprint,
			sprint_state = "sprint_out",
			wanted_move_speed = 5.5,
			mover_state = { lock_direction = false, constant_movement = false },
			input = { sprint = true, movement = Vector3(1, 0, 0), aim = Vector3(0, 0, 0) },
		},
	}
	sprint_update_called = 0
	CharacterSubstateSprint.update(u_self, jog_rdata, 0.016)
	assert(sprint_update_called == 0 and jog_rdata.state.current_substate == CharacterSubstateJog and jog_rdata.state.sprint_state == "done",
		"noslide must abort sprint_out coasting immediately during reload")

	-- [2] strat_nostep：输完最后一下向右按着不松，0.2s 内持续拦住右，过 0.2s 自动放开
	local s_inp = { move_right = true, move_left = false, move_forward = false, move_back = false }
	local s_data = { state = { input_state = { pad_number = 0 }, input = s_inp, current_state = CharacterStateStratagemsThrow } }
	cmds = {}
	CharacterStateStratagems.on_enter(u_self, s_data)
	assert(#cmds == 1 and cmds[1].cmd == "change_controls" and cmds[1].val.set_static.move[1] == 0, "strat_nostep on_enter must lock move to 0")
	CharacterStateStratagems.on_exit(u_self, s_data, CharacterStateStratagemsThrow)
	cmds = {}
	fake_time = 10.05
	CharacterStateMachine.update(u_self, s_data, 0.016)
	assert(#cmds == 0, "strat_nostep must hold right key blocked during 0.2s window")
	fake_time = 10.25
	CharacterStateMachine.update(u_self, s_data, 0.016)
	assert(#cmds == 1 and cmds[1].val.remove_static and cmds[1].val.remove_static[1] == "move", "strat_nostep must release move after 0.2s")

	-- [3] 复活防卡死（切换 avatar_unit 为已死单位验证竞态补齐 + 3 档渐进兜底）
	fake_game.players[1].player_go.get = function(_, k)
		if k == "index" then return 1 end
		if k == "has_extracted" then return false end
		if k == "avatar_unit" then return u_dead end
		return nil
	end
	StateGame.rpc_on_respawn(fake_game, "host", u_dead._pos, u_mate, nil, { 1 })
	assert(fake_game.players[1].has_sent_respawn_request == true and fake_game.players[1].spawn_timer == 3,
		"rpc_on_respawn must fill has_sent_respawn_request and trigger spawn_timer")
	for step = 0, 3 do
		StateGame.spawn_local_player(fake_game, u_dead._pos, 1, 0)
		local ent = fake_game.spawn_manager.queued_spawns[#fake_game.spawn_manager.queued_spawns]
		if step == 0 then
			assert(ent.keep_inside_screen == true and ent.perform_overlap == true, "step 0 keeps vanilla")
			StateGame.on_entity_spawn_inside_screen_failed(fake_game, { player_index = 1, pad_number = 0 })
		elseif step == 1 then
			assert(ent.keep_inside_screen == false and ent.perform_overlap == true and ent.retries == 140, "step 1 drops screen frustum")
			StateGame.on_entity_spawn_failed(fake_game, { player_index = 1, pad_number = 0 })
		elseif step == 2 then
			assert(ent.keep_inside_screen == false and ent.perform_overlap == false and ent.spawn_pos == u_mate._pos, "step 2 drops overlap & uses alive teammate pos")
			StateGame.on_entity_spawn_failed(fake_game, { player_index = 1, pad_number = 0 })
		else
			assert(ent.has_spawned == true and ent.position[1] == 12 and ent.position[2] == 24, "step 3 forces native spawn")
		end
	end
	StateGame.on_entity_spawned(fake_game, u_self, "characters/helldiver_private_01/helldiver_private_01", u_mate._pos, nil, { player_index = 1, pad_number = 0 })
end

-- ============================================================
-- 4: hellbox_jump_fix.lua（分屏 + 大体型跳包不误报 can_not_jump）
-- ============================================================
do
	local p2 = { _alive = true, _pos = Vector3(0, 0, 0), _scale = 2.5 }
	local self_actor = { _unit = p2 }
	local ground_u = { _alive = true, _surface = true }
	local ground_actor = { _unit = ground_u }
	local ray_calls = 0
	local anim_ev = nil

	Vector3 = Vector3Mock
	Vector3Aux = {
		unbox = function(v) return make_v3_mt(vec3(v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0)) end,
		box = function(dst, v) dst = dst or {}; dst.x, dst.y, dst.z = v.x, v.y, v.z; return dst end,
	}
	Quaternion = {
		forward = function() return Vector3(1, 0, 0) end,
		look = function() return {} end,
	}
	Actor = { unit = function(a) return a and a._unit or nil end }
	Unit = {
		alive = function(u) return type(u) == "table" and u._alive == true end,
		world_position = function(u) return u._pos end,
		world_rotation = function() return {} end,
		set_local_rotation = function() end,
		has_data = function(u, k) return k == "surface_properties" and u._surface == true end,
		mover_fits_at = function(u, pos) return true end,
	}
	EntityAux = {
		owned = function(u) return u == p2 end,
		has_component = function(u, c) return u == p2 and c == "character" end,
		queue_command = function() end,
		queue_command_master = function() end,
		queue_command_master_interface = function() end,
	}
	CameraManager = {
		-- 模拟分屏下队友镜头（is_position_inside_frustum）返回 false，而个人镜头 world_to_viewport 在屏内
		is_position_inside_frustum = function() return false end,
		world_to_viewport = function(_, pos) return Vector3(960, 540, 10) end,
	}
	Application = { resolution = function() return 1920, 1080 end }
	HellBoxPlay = { split_on = function() return true end }
	CustomModifiersMod = { scaled_units = { [p2] = 2.5 } }
	CharacterStateMachine = {
		change_state = function() end,
		animation_event = function(_, ev) anim_ev = ev end,
	}
	CharacterStateIdle = { name = "CharacterStateIdle" }
	PhysicsWorld = {
		make_raycast = function(_, cb)
			return {
				cast = function(_, from, dir, len)
					ray_calls = ray_calls + 1
					if ray_calls == 1 then
						-- 第 1 次水平前向射线：模拟 2.5x 巨型自己被射线打到（应当忽略自己并继续穿透，而不是退回 distance<4 取消起跳）
						cb(true, Vector3(from.x + 1.0, from.y, from.z), 1.0, Vector3(-1, 0, 0), self_actor)
					elseif ray_calls == 2 then
						-- 穿透后未撞墙
						cb(false)
					else
						-- 向下地表射线命中合法地面
						cb(true, Vector3(from.x, from.y, 0.0), 4.0, Vector3(0, 0, 1), ground_actor)
					end
				end,
			}
		end,
	}
	World = { physics_world = function() return {} end }
	weak_reference = function(t) return { value = t } end
	WorldManager = { get_world_proxy = function() return { get_physics_world = function() return {} end, get_world = function() return {} end } end }
	CharacterStateJump = { on_enter = function() end, update = function() end, on_exit = function() end }
	HellBoxJumpFix = nil
	assert(loadstring(read_all("mod/src/hellbox_jump_fix.lua"), "mod/src/hellbox_jump_fix.lua"))()

	local st = {
		input = { movement = Vector3(1, 0, 0) },
		mover_state = { keep_inside_screen = false, movement = Vector3(1, 0, 0) },
		inventory_state = { backpack = nil },
		jump_distance = 12,
		jump_state = 2, -- ST_DIST
	}
	local ctx = { state = st }
	local fake_sm = {
		handle_health_status_change = function() return false end,
		world_proxy = { get_physics_world = function() return {} end, get_world = function() return {} end },
		entity_manager = { get_slave_entities = function() return {} end },
	}
	CharacterStateJump.on_enter(p2, ctx, nil, 0.016, fake_sm)
	-- 推进 ST_SHIELD -> ST_DIST -> ST_TARGET -> ST_AIR
	for _ = 1, 5 do
		CharacterStateJump.update(p2, ctx, 0.016, fake_sm)
	end
	assert(anim_ev ~= "can_not_jump" and st.jump_state >= 4,
		"hellbox_jump_fix must ignore 2.5x self-hit and allow split-screen jump instead of failing with can_not_jump")

	-- 4b: 报复打击外墙（z=2.40m）/ 悬崖深坑（z=-1.2m）/ 墙顶站敌人不穿墙 / 2.5x 巨人遇 4m 高墙均必须按原版 (-0.5, 0.5) & CHECK_Z=4 拦下！
	local wall_u = { _alive = true, _surface = true }
	local wall_actor = { _unit = wall_u }
	local enemy_u = { _alive = true, _enemy = true }
	local enemy_actor = { _unit = enemy_u }
	local orig_has_comp = EntityAux.has_component
	EntityAux.has_component = function(u, c)
		if u == p2 and c == "customization" then return true end
		if u == enemy_u and c == "enemy" then return true end
		return orig_has_comp(u, c)
	end
	local last_comm = nil
	local last_state = nil
	CharacterStateMachine.change_state = function(_, _, ns) last_state = ns end
	local fake_sm_block = {
		handle_health_status_change = function() return false end,
		world_proxy = { get_physics_world = function() return {} end, get_world = function() return {} end },
		entity_manager = { get_slave_entities = function() return {} end },
		queue_command_master = function(_, _, comp, cmd, ev)
			if comp == "customization" and cmd == "communication_event" then last_comm = ev end
		end,
	}

	local function run_jump_scenario(mode)
		last_comm = nil
		last_state = nil
		local call_i = 0
		PhysicsWorld.make_raycast = function(_, cb)
			return {
				cast = function(_, from, dir, len)
					call_i = call_i + 1
					if dir.z == 0 then
						-- 水平墙体射线：验证始终保持原版 CHECK_Z=4、不抬高到 7m 也不前移跳过近墙
						assert(math.abs(from.z - 4.0) < 1e-3, "horizontal wall raycast must stay at vanilla CHECK_Z=4 (got " .. tostring(from.z) .. ")")
						if mode == "tall_wall" then
							cb(true, Vector3(from.x + 2.0, from.y, from.z), 2.0, Vector3(-1, 0, 0), wall_actor)
						else
							cb(false)
						end
					else
						-- 向下落点射线
						if mode == "arena_wall" then
							cb(true, Vector3(from.x, from.y, 2.40), 47.6, Vector3(0, 0, 1), wall_actor)
						elseif mode == "deep_pit" then
							cb(true, Vector3(from.x, from.y, -1.20), 51.2, Vector3(0, 0, 1), wall_actor)
						elseif mode == "enemy_on_wall" then
							if from.z > 3.1 then
								cb(true, Vector3(from.x, from.y, 3.10), from.z - 3.10, Vector3(0, 0, 1), enemy_actor)
							elseif from.z > 2.40 then
								cb(true, Vector3(from.x, from.y, 2.40), from.z - 2.40, Vector3(0, 0, 1), wall_actor)
							else
								-- 若 next_z 错误瞬移到 0.45 以下，就会穿墙打中底层地面 0.0！
								cb(true, Vector3(from.x, from.y, 0.0), from.z, Vector3(0, 0, 1), ground_actor)
							end
						end
					end
				end,
			}
		end
		local s2 = {
			input = { movement = Vector3(1, 0, 0) },
			mover_state = { keep_inside_screen = true, movement = Vector3(1, 0, 0) },
			inventory_state = { backpack = nil },
		}
		local c2 = { state = s2 }
		CharacterStateJump.on_enter(p2, c2, nil, 0.016, fake_sm_block)
		for _ = 1, 20 do
			if last_state == CharacterStateIdle then break end
			CharacterStateJump.update(p2, c2, 0.016, fake_sm_block)
		end
		return s2, last_comm, last_state
	end

	local s_aw, comm_aw, st_aw = run_jump_scenario("arena_wall")
	assert(st_aw == CharacterStateIdle and comm_aw == "can_not_jump" and s_aw.jump_state ~= 4,
		"jump onto +2.40m Genocide outer wall MUST be rejected with can_not_jump")

	local s_pit, comm_pit, st_pit = run_jump_scenario("deep_pit")
	assert(st_pit == CharacterStateIdle and comm_pit == "can_not_jump" and s_pit.jump_state ~= 4,
		"jump into -1.20m deep pit MUST be rejected with can_not_jump")

	local s_ew, comm_ew, st_ew = run_jump_scenario("enemy_on_wall")
	assert(st_ew == CharacterStateIdle and comm_ew == "can_not_jump" and s_ew.jump_state ~= 4,
		"enemy standing on +2.40m wall MUST NOT tunnel raycast below wall to z=0 ground")

	local s_tw, comm_tw, st_tw = run_jump_scenario("tall_wall")
	assert(st_tw == CharacterStateIdle and comm_tw == "can_not_jump" and s_tw.jump_state ~= 4,
		"2.5x giant facing 4m tall wall at dist=2 MUST be blocked at CHECK_Z=4")
	EntityAux.has_component = orig_has_comp
end

-- ============================================================
-- 5: hellbox_seat_exit_fix.lua（斜坡防穿地 + 保留悬崖地形杀）
-- ============================================================
do
	HellBoxOptions = { seat_exit_fix = true }
	HellBoxSeatExitFix = nil
	Vector3 = Vector3Mock
	local ground_mode = "slope" -- "slope" | "cliff"
	local ground_u = { _alive = true, _surface = true }
	local ground_actor = { _unit = ground_u }
	Actor = { unit = function(a) return a and a._unit or nil end }
	PhysicsWorld = {
		immediate_raycast = function(pw, from, dir, len, mode, cf_k, cf_v)
			if ground_mode == "slope" then
				return true, Vector3(from.x, from.y, 0.0), 2.0, Vector3(0, 0, 1), ground_actor
			end
			return false
		end,
	}
	World = { physics_world = function() return {} end }
	WorldManager = { get_world_proxy = function() return { get_world = function() return {} end } end }
	Unit = {
		alive = function(u) return type(u) == "table" and u._alive == true end,
		world_position = function(u) return u._pos end,
		has_data = function(u, k) return k == "surface_properties" and u._surface == true end,
		mover_fits_at = function() return true end,
	}
	local sent_pos = nil
	SeatComponent = {
		trigger_rpc_event_to = function(self, peer, ev, veh, ch, seat_idx, pos, rot)
			sent_pos = pos
		end,
	}
	CharacterComponent = {
		rpc_on_exit_seat = function(self, sender, veh, ch, seat_idx, pos, rot)
			sent_pos = pos
		end,
	}
	assert(loadstring(read_all("mod/src/hellbox_seat_exit_fix.lua"), "mod/src/hellbox_seat_exit_fix.lua"))()
	local veh = { _alive = true, _pos = Vector3(5, 5, 0) }
	local ch = { _alive = true, _pos = Vector3(5, 5, 0) }

	-- 5a: 斜坡车门落到地表下方 z=-0.284 -> 抬升到 z=0.05
	ground_mode = "slope"
	sent_pos = nil
	SeatComponent.trigger_rpc_event_to({ world_proxy = { get_physics_world = function() return {} end } }, "all", "rpc_on_exit_seat", veh, ch, 1, Vector3(6, 5, -0.284), nil)
	assert(sent_pos and math.abs(sent_pos.z - 0.05) < 1e-3, "seat_exit_fix must lift subterranean exit_pos to ground + 0.05")

	-- 5b: 悬崖外下方无地面 -> 不干预，保留地形杀
	ground_mode = "cliff"
	sent_pos = nil
	SeatComponent.trigger_rpc_event_to({ world_proxy = { get_physics_world = function() return {} end } }, "all", "rpc_on_exit_seat", veh, ch, 1, Vector3(6, 5, -0.284), nil)
	assert(sent_pos and math.abs(sent_pos.z - (-0.284)) < 1e-3, "seat_exit_fix must NOT intervene over a cliff")
end

-- ============================================================
-- 6: hellbox_pod_exit_fix.lua（飞船出舱卡死超时收尾）
-- ============================================================
do
	HellBoxOptions = { pod_exit_fix = true }
	HellBoxPodExitFix = nil
	local pod = { _alive = true }
	local ch = { _alive = true }
	local seat_cfg = { name = "drop_pod", mover_must_fit = false, exit_time = 1.0 }
	local disp = {
		seat_info = seat_cfg,
		current_seat_unit = nil,
		is_seated = false,
		exit_vehicle_interpolation = 0.5,
		mover_state = { position = { 1, 2, 0 } },
		rotation_angle = 0,
	}
	local handled_count = 0
	CharacterStateSeated = {
		update = function() end,
	}
	CharacterComponent = {
		command_master = function(self, u, ctx, cmd, data)
			if cmd == "exit_seat" then
				ctx.state.current_seat_unit = nil
				ctx.state.seat_exit_position_set = true
			end
		end,
		handle_seated = function(self, u, ctx, dt)
			handled_count = handled_count + 1
			disp.seat_info = nil
			disp.exit_vehicle_interpolation = nil
		end,
	}
	SeatComponent = {
		get_seat_settings = function() return seat_cfg end,
	}
	Unit = { alive = function(u) return type(u) == "table" and u._alive == true end }
	EntityAux = {
		owned = function(u) return u == ch end,
		state = function(u, c)
			if c == "health" then return { is_dead = false, is_downed = false } end
			if c == "character" then return disp end
			return nil
		end,
	}
	local menu_state = { entity_manager = { get_component = function() return CharacterComponent end } }
	Boot = { state_machine = { current_state_name = "menu", state = menu_state } }
	assert(loadstring(read_all("mod/src/hellbox_pod_exit_fix.lua"), "mod/src/hellbox_pod_exit_fix.lua"))()

	local st = {
		current_seat_unit = pod,
		current_seat_index = 1,
		current_state = CharacterStateSeated,
		new_state = nil,
		waiting_for_blocked_raycast_num = 0,
	}
	local ctx = { state = st }
	CharacterComponent:command_master(ch, ctx, "exit_seat", { seat_unit = pod, seat_index = 1, exit_position = Vector3(1, 2, 0) })
	-- 每帧 dt 上限 0.25s：15 帧 = 3.75s（未超 exit_time+3 = 4.0s）：不触发
	for _ = 1, 15 do
		CharacterStateSeated.update(ch, ctx, 0.25, CharacterComponent)
	end
	assert(handled_count == 0 and disp.seat_info == seat_cfg, "pod_exit_fix must wait until exit_time + 3s")
	-- 再推进 2 帧（总计 4.25s > 4.0s）：强制触发 handle_seated 收尾
	for _ = 1, 2 do
		CharacterStateSeated.update(ch, ctx, 0.25, CharacterComponent)
	end
	assert(handled_count == 1 and disp.seat_info == nil, "pod_exit_fix must force handle_seated cleanup after timeout")
end

-- ============================================================================
-- 8) 开发者全数据版隐藏开关（allow_plain_join）：
--    公开版编译态锁死 false（照常拦人 + 触发 mixed）；
--    全数据版开启后跳过进房拦人与 mixed 暂停玩法，关闭后立刻恢复拦人与检测（含已进房普通玩家）。
-- ============================================================================
do
	local function run_gate_sandbox(dev_flag)
		local env = {
			pairs = pairs, ipairs = ipairs, type = type, tostring = tostring, tonumber = tonumber,
			pcall = pcall, rawget = rawget, rawset = rawset, math = math, string = string, table = table,
		}
		env._G = env
		local t_now = 100.0
		env.Application = { time_since_launch = function() return t_now end }
		env.HellBoxAlive = { on = function() return true end, off = function() return false end }
		env.HellBoxOptions = { allow_plain_join = false }
		env.HellBoxPlay = { hex_play = function() return true end }
		env.Network = { peer_id = function() return "host_p" end }
		local lobby_obj = {
			lobby = "lob_1",
			backend_type = "LAN",
			is_valid = function() return true end,
			is_host = function() return true end,
			lobby_host = function() return "host_p" end,
		}
		env.NetworkGlobal = { lobby = lobby_obj }
		local accepted, denied = {}, {}
		local game_st = {
			players = {
				{ player_go = { exists = function() return true end, owned = function() return true end, owner = function() return "host_p" end } },
			},
		}
		env.Boot = { state_machine = { get_current_state_name = function() return "game" end, get_current_state = function() return game_st end } }
		env.StateMenu = { rpc_on_join_request = function(_self, peer) accepted[#accepted + 1] = peer end }
		env.StateGame = { rpc_on_join_request = function(_self, peer) accepted[#accepted + 1] = peer end }
		env.StateMissionStart = { rpc_on_join_request = function(_self, peer) accepted[#accepted + 1] = peer end }
		env.StateMissionEnd = { rpc_on_join_request = function(_self, peer) accepted[#accepted + 1] = peer end }
		env.WorldManager = { update = function() end }

		local src = read_all("mod/src/hellbox_room_gate.lua")
			:gsub('"@HELLBOX_DEV_BUILD@"', dev_flag and '"1"' or '""')
		local chunk = assert(loadstring(src, "room_gate_dev_" .. tostring(dev_flag)))
		setfenv(chunk, env)
		chunk()

		local router = {
			transmit_to = function(_self, peer, rpc, reason)
				if rpc == "rpc_on_join_denied" then denied[#denied + 1] = { peer = peer, reason = reason } end
			end,
		}
		local inst = { network_router = router }
		return env, inst, game_st, accepted, denied, function(dt) t_now = t_now + (dt or 2.0) end
	end

	-- 8a) 公开版：即便强改 HellBoxOptions.allow_plain_join=true，依然拒无 MOD 玩家进房 & mixed 暂停玩法
	local penv, pinst, pgame, pacc, pden, ptick = run_gate_sandbox(false)
	penv.HellBoxOptions.allow_plain_join = true
	penv.StateGame.rpc_on_join_request(pinst, "plain_p", "gh", "vanilla_eh", "np", 1)
	assert(#pacc == 0 and #pden == 1 and pden[1].peer == "plain_p", "public build must still deny plain joiner even if option forced true")
	pgame.players[2] = { player_go = { exists = function() return true end, owned = function() return false end, owner = function() return "plain_p" end } }
	ptick(2.0)
	assert(penv.HellBoxRoomGate.mixed() == true and penv.HellBoxRoomGate.play_blocked() == true,
		"public build must still trigger mixed/play_blocked when plain player present")

	-- 8b) 全数据版：默认拦人 -> 开启后放行进房且不触发 mixed -> 关回后立刻恢复拦人与 mixed 暂停
	local denv, dinst, dgame, dacc, dden, dtick = run_gate_sandbox(true)
	denv.StateGame.rpc_on_join_request(dinst, "plain_a", "gh", "vanilla_eh", "np", 1)
	assert(#dacc == 0 and #dden == 1, "dev build default (allow_plain_join=false) must deny plain joiner")

	denv.HellBoxOptions.allow_plain_join = true
	denv.StateGame.rpc_on_join_request(dinst, "plain_b", "gh", "vanilla_eh", "np", 1)
	assert(#dacc == 1 and dacc[1] == "plain_b" and #dden == 1, "dev build allow_plain_join=true must allow plain joiner")
	assert(denv.HellBoxRoomGate.join_hb["plain_b"] == false, "join_hb still records plain_b=false for later re-enable")
	dgame.players[2] = { player_go = { exists = function() return true end, owned = function() return false end, owner = function() return "plain_b" end } }
	dtick(2.0)
	assert(denv.HellBoxRoomGate.mixed() == false and denv.HellBoxRoomGate.play_blocked() == false,
		"dev build allow_plain_join=true keeps host gameplay/data active (mixed=false)")

	-- 关闭开关：立刻恢复拦新来的无 MOD 玩家，并立刻检测到已在房内的无 MOD 玩家
	denv.HellBoxOptions.allow_plain_join = false
	dtick(2.0)
	assert(denv.HellBoxRoomGate.mixed() == true and denv.HellBoxRoomGate.play_blocked() == true,
		"dev build toggling allow_plain_join back to false immediately re-enables mixed detection")
	-- 即使先有房内普通玩家导致 mixed=true，再切回 allow_plain_join=true 也能立刻恢复玩法
	denv.HellBoxOptions.allow_plain_join = true
	dtick(2.0)
	assert(denv.HellBoxRoomGate.mixed() == false and denv.HellBoxRoomGate.play_blocked() == false,
		"dev build re-enabling allow_plain_join mid-round immediately unblocks gameplay")
	-- 再次关回并测试无普通玩家进房拦人（清空 players[2] + 清 round 模拟回飞船重新拦人）
	denv.HellBoxOptions.allow_plain_join = false
	dgame.players[2] = nil
	denv.HellBoxRoomGate.round = nil
	dtick(2.0)
	assert(denv.HellBoxRoomGate.mixed() == false, "clean room after plain player leaves")
	denv.StateGame.rpc_on_join_request(dinst, "plain_c", "gh", "vanilla_eh", "np", 1)
	assert(#dacc == 1 and #dden == 2 and dden[2].peer == "plain_c",
		"dev build toggling allow_plain_join back to false immediately denies new plain joiners")
end

os.getenv = orig_getenv
print("PASS: qol_and_hop_check.lua (noslide+SingleRoundReload / strat_nostep / RespawnGuard / JumpFix / SeatExitFix / PodExitFix / DevAllowPlainJoin)")
