-- 8 人房间：飞船出发舱每舱 2 人 & 「只让 HellBox 玩家进」离线检查（2026-11-29）。
-- 用法：luajit tools/mp8_pod_check.lua [hellbox_8p.lua]
-- 测什么：
--   1. 出发舱设置表（照抄 unknown_891d973a13126b76.lua，含 __protected_table 场景）幂等补到 2 个座位，1 号座位字段原样
--   2. 全是 8 人模式房间（8 人在场）：同舱先后进 2 人分别坐 1/2 号，第 3 人被拒；1 人时舱保持开着、2 人过 2.5 秒关；4 舱各 2 人后倒计时压到 3 秒
--   3. 房里有原版玩家：第 1 人必坐 1 号（即使原版 actor_to_seat 映射到 2），第 2 人被拒，1 人即关舱
--   4. 1 号座位人出舱、2 号有人：下一个人坐 1 号
--   5. 所有在场人进舱（如 3 人：2+1）→ 1 人的舱也关；menu_state 到 BRIEFING 后有人的舱都关、空舱保持开着
--   6. 客机 can_interact（含 setup_slave 先 reload_slave 再赋 seat_info 时序）：空/半满/满/有原版玩家及朝向判断均正常
--   7. draw_ui：有空座画 1 次、满员 0 次，调完和原版抛错均还原 seat_info / seated_units；command_master 原版抛错还原 actor_to_seat
--   8. 进房：HB_ONLY 开/关、2 号座位有人时拒原版、离开飞船超过 POD_STALE 后不误拒原版
--   9. 有原版玩家时 2 号座位有人：房主发 rpc_on_want_to_exit_seat，1 秒内不重发、超过 1 秒重发
--  10. 规则过期：StateMenu.update 超过 POD_STALE 秒没跑 → 回到每舱 1 人（update_masters 走原版）
local path = arg[1] or "mod/src/hellbox_8p.lua"
local pass, fail = 0, 0

local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. msg)
	end
end

local fh = assert(io.open(path, "rb"))
local raw_src = fh:read("*a")
fh:close()

local function load_source(hb_only)
	local s = raw_src:gsub('"@HELLBOX_8P@"', '"1"'):gsub('"@HELLBOX_8P_HUD@"', '"rows"')
	s = s:gsub('"@HELLBOX_8P_ONLY@"', hb_only and '"1"' or '""')
	return s
end

-- 简易向量/四元数运算（支持 unknown_891d973a13126b76.lua:18-25 朝向判断）
local vec_mt
vec_mt = {
	__sub = function(a, b)
		return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, vec_mt)
	end
}

local function V3(x, y, z)
	return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec_mt)
end

local Vector3 = {
	normalize = function(v)
		local len = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
		if len == 0 then
			return V3(0, 0, 0)
		end
		return V3(v.x / len, v.y / len, v.z / len)
	end,
	dot = function(a, b)
		return a.x * b.x + a.y * b.y + a.z * b.z
	end
}

local Quaternion = {
	forward = function(q)
		return q.fwd or V3(0, 1, 0)
	end
}

-- 照抄原版 unknown_891d973a13126b76.lua:1-28
local function make_vanilla_pod_settings(Unit_ref, protected)
	local raw = {
		drop_pod_info = {
			open_delay = 0,
			close_delay = 2.5
		},
		seat_info = {
			{
				enter_animation = "climb_in_to_pod",
				name = "drop_pod",
				mover_must_fit = false,
				alternative_exit_input = "melee",
				exit_time = 2.4,
				attach_node = "j_character_attach",
				actor = "c_interact_collision",
				enter_time = 3,
				exit_animation = "climb_out_of_pod",
				enter_node = "j_character_climb_in",
				can_interact = function(arg_1_0, arg_1_1, arg_1_2)
					local var_1_0 = Quaternion.forward(Unit_ref.world_rotation(arg_1_0, 0))
					local var_1_1 = Unit_ref.world_position(arg_1_0, 0)
					local var_1_2 = Unit_ref.world_position(arg_1_2, 0)
					local var_1_3 = Vector3.normalize(var_1_1 - var_1_2)

					return Vector3.dot(var_1_0, var_1_3) > 0.7
				end
			}
		}
	}

	if not protected then
		return raw, raw
	end

	local function wrap_ro(tbl)
		return setmetatable({}, {
			__index = function(_, k)
				if k == "__protected_table" then
					return tbl
				end
				return tbl[k]
			end,
			__newindex = function()
				error("protected table write")
			end
		})
	end

	raw.seat_info[1] = wrap_ro(raw.seat_info[1])
	local inner_seats = raw.seat_info
	raw.seat_info = wrap_ro(inner_seats)
	return wrap_ro(raw), inner_seats
end

-- 构造一个完整可控的假环境
local function make_harness(opts)
	opts = opts or {}
	local me = opts.me or "11000010000001"
	local host_peer = opts.host_peer or me
	local now = opts.start_time or 10.0
	local logs = {}
	local rpcs_seat = {}
	local rpcs_router = {}
	local seat_cmds = {}
	local draw_calls = 0
	local draw_should_error = false
	local cmd_should_error = false
	local vanilla_drop_pod_calls = 0
	local accepted_joins = {}

	local Unit = {}
	function Unit.alive(u)
		return type(u) == "table" and u.alive ~= false
	end
	function Unit.find_actor(u, name)
		return u.actors_by_name and u.actors_by_name[name] or nil
	end
	function Unit.num_actors(u)
		return u.actors and #u.actors or 0
	end
	function Unit.actor(u, idx_or_name)
		if type(idx_or_name) == "string" then
			local idx = u.actors_by_name and u.actors_by_name[idx_or_name]
			return idx ~= nil and u.actors[idx + 1] or nil
		end
		return u.actors and u.actors[idx_or_name + 1] or nil
	end
	function Unit.world_position(u, _node)
		return u.pos or V3(0, 0, 0)
	end
	function Unit.world_rotation(u, _node)
		return u.rot or { fwd = V3(0, 1, 0) }
	end
	function Unit.has_data()
		return false
	end

	local Actor = {
		position = function(a)
			return a.pos or V3(0, 0, 0)
		end
	}

	local pod_settings, pod_seats_raw = make_vanilla_pod_settings(Unit, opts.protected)
	local vehicle_settings = {
		seat_info = {
			{ name = "driver", attach_node = "j_driver", actor = "c_driver" }
		}
	}

	local LuaSettingsManager = {}
	function LuaSettingsManager:get_settings_by_unit_path(unit_path)
		if unit_path == "gameobjects/gameobject_hellpod_menu" then
			return pod_settings
		end
		return nil
	end
	function LuaSettingsManager:get_settings_by_unit(u)
		return u.settings or pod_settings
	end

	local LoadoutSettings = {
		get_upgraded_settings = function(u)
			return u.settings or pod_settings
		end
	}

	local EntityAux = {
		has_component = function(u, name)
			return u and u.components and u.components[name] ~= nil
		end,
		has_component_master = function(u, name)
			return u and u.master_components and u.master_components[name] ~= nil
		end,
		state = function(u, name)
			return u.components[name].state
		end,
		state_master = function(u, name)
			return u.master_components[name].state
		end,
		owner = function(u)
			return u and u.owner or nil
		end,
		has_interface = function()
			return false
		end
	}

	-- 照抄原版 DropPodComponent.update_masters（lua__components__drop_pod_component.lua:26-65）
	local DropPodComponent = {}
	function DropPodComponent.update_masters(arg_4_0, arg_4_1, arg_4_2)
		vanilla_drop_pod_calls = vanilla_drop_pod_calls + 1
		for iter_4_0, iter_4_1 in pairs(arg_4_1) do
			local var_4_0 = iter_4_1.state
			local var_4_1 = iter_4_1.settings.drop_pod_info

			if not var_4_0.is_dropped and not var_4_0.is_disabled then
				local var_4_2 = true
				local var_4_3 = EntityAux.state_master(iter_4_0, "seat")

				for iter_4_2 = 1, 4 do
					if Unit.alive(var_4_3.seated_units[iter_4_2]) then
						var_4_2 = false

						break
					end
				end

				if var_4_2 ~= var_4_0.do_open then
					var_4_0.do_open = var_4_2

					if var_4_0.do_open then
						var_4_0.delay = var_4_1.open_delay
					else
						var_4_0.delay = var_4_1.close_delay
					end
				end

				if var_4_0.do_open ~= var_4_0.is_open then
					var_4_0.delay = var_4_0.delay - arg_4_2

					if var_4_0.delay < 0 then
						var_4_0.is_open = var_4_0.do_open
						var_4_0.dirty = true
					end
				end
			end

			arg_4_0:queue_command_master(iter_4_0, "seat", "set_enabled", var_4_0.is_open and not var_4_0.is_disabled)
		end
	end

	-- 照抄原版 SeatComponent（lua__components__seat_component.lua:20-77, 178-185, 284-328, 422-464）
	local SeatComponent = {}
	local function var_0_3(arg_3_0, arg_3_1)
		local var_3_0 = arg_3_1.state
		local var_3_1 = LoadoutSettings.get_upgraded_settings(arg_3_0).seat_info
		local var_3_2 = {}

		var_3_0.actor_to_seat = var_3_2

		for iter_3_0, iter_3_1 in ipairs(var_3_1) do
			local var_3_3 = Unit.find_actor(arg_3_0, iter_3_1.actor)

			assert(var_3_3 ~= nil, "actor not found")

			var_3_2[var_3_3] = iter_3_0
		end
	end

	function SeatComponent.reload_master(arg_4_0, arg_4_1, arg_4_2)
		var_0_3(arg_4_1, arg_4_2)
	end

	function SeatComponent.reload_slave(arg_5_0, arg_5_1, arg_5_2)
		var_0_3(arg_5_1, arg_5_2)

		local var_5_0 = arg_5_2.state
		local var_5_1 = LoadoutSettings.get_upgraded_settings(arg_5_1).seat_info

		function var_5_0.can_interact(arg_6_0, arg_6_1)
			if not var_5_0.enabled then
				return false
			end

			local var_6_0 = -1

			for iter_6_0 = 0, Unit.num_actors(arg_5_1) - 1 do
				if Unit.actor(arg_5_1, iter_6_0) == arg_6_1 then
					var_6_0 = iter_6_0

					break
				end
			end

			local var_6_1 = var_5_0.actor_to_seat[var_6_0]

			if var_6_1 == nil then
				return false
			end

			if var_5_0.seated_units[var_6_1] ~= nil then
				return false
			end

			if var_5_1[var_6_1].can_interact ~= nil then
				return var_5_1[var_6_1].can_interact(arg_5_1, arg_5_2, arg_6_0)
			end

			return true
		end
	end

	function SeatComponent.setup_slave(arg_10_0, arg_10_1, arg_10_2)
		-- 照抄原版 lua__components__seat_component.lua:178-184：先 reload_slave，再赋 seat_info
		arg_10_0:reload_slave(arg_10_1, arg_10_2)

		local var_10_0 = arg_10_2.state
		local var_10_1 = LoadoutSettings.get_upgraded_settings(arg_10_1)

		var_10_0.seat_info = var_10_1.seat_info
	end

	function SeatComponent.command_master(arg_13_0, arg_13_1, arg_13_2, arg_13_3, arg_13_4)
		local var_13_0 = arg_13_2.state

		if cmd_should_error then
			error("simulated command_master error")
		end

		if arg_13_3 == "set_enabled" then
			var_13_0.enabled = arg_13_4
		elseif arg_13_3 == "interact" then
			if var_13_0.enabled then
				local var_13_2 = var_13_0.actor_to_seat[arg_13_4.actor]

				assert(var_13_2 ~= nil, "The supplied actor is not a defined seat.")

				local var_13_3 = EntityAux.owner(arg_13_4.interactor)

				if var_13_0.seated_units[var_13_2] == nil then
					assert(EntityAux.has_component(arg_13_4.interactor, "character"), "Non character")
					arg_13_0:trigger_rpc_event_to(var_13_3, "rpc_on_interact_acknowledge", arg_13_1, arg_13_4.interactor, true)
					arg_13_0:trigger_rpc_event_to(var_13_3, "rpc_on_enter_seat", arg_13_1, arg_13_4.interactor, var_13_2)

					var_13_0.seated_units[var_13_2] = arg_13_4.interactor
				else
					arg_13_0:trigger_rpc_event_to(var_13_3, "rpc_on_interact_acknowledge", arg_13_1, arg_13_4.interactor, false)
				end
			end
		end
	end

	function SeatComponent.draw_ui(arg_14_0, arg_14_1, arg_14_2, arg_14_3)
		local var_14_0, var_14_1 = unpack(arg_14_1)

		if not Unit.alive(var_14_0) then
			return
		end

		local var_14_2 = var_14_1.state
		local var_14_3 = var_14_2.seat_info

		if not var_14_2.enabled then
			return
		end

		if draw_should_error then
			error("simulated draw_ui error")
		end

		for iter_14_0, iter_14_1 in ipairs(var_14_3) do
			if var_14_2.seated_units[iter_14_0] == nil then
				local var_14_4 = "LOC:" .. tostring(iter_14_1.name)
				local var_14_5 = Unit.actor(var_14_0, iter_14_1.actor)

				if var_14_5 then
					local var_14_6 = Actor.position(var_14_5)

					arg_14_0.hud:draw_interactable(arg_14_1, arg_14_2, arg_14_3, var_14_4, 36, nil, nil, var_14_6, nil, var_14_5)
				end
			end
		end
	end

	-- 照抄原版 StateMenu.get_occupied_drop_pod_count（lua__states__state_menu.lua:3423-3442）和 update_host COUNTDOWN（1680-1730）
	local StateMenu = {}
	function StateMenu.get_occupied_drop_pod_count(arg_47_0)
		local var_47_0 = 0
		local var_47_1 = arg_47_0.entity_manager:get_master_entities("drop_pod")

		for iter_47_0, iter_47_1 in pairs(var_47_1) do
			if EntityAux.has_component(iter_47_0, "seat") then
				local var_47_2 = EntityAux.state(iter_47_0, "seat")

				for iter_47_2 = 1, 4 do
					local var_47_3 = var_47_2.seated_units[iter_47_2]

					if Unit.alive(var_47_3) and EntityAux.has_component(var_47_3, "health") and not EntityAux.state(var_47_3, "health").is_dead then
						var_47_0 = var_47_0 + 1
					end
				end
			end
		end

		return var_47_0
	end

	function StateMenu.get_active_players(arg_48_0)
		local out = {}

		for i, pl in ipairs(arg_48_0.players or {}) do
			if pl.player_go and pl.player_go:exists() then
				out[#out + 1] = { player_index = i }
			end
		end

		return out
	end

	function StateMenu.update_host(arg_9_0, dt)
		local var_0_2 = 30
		local var_9_5 = arg_9_0.menu_state ~= arg_9_0.last_menu_state

		arg_9_0.last_menu_state = arg_9_0.menu_state

		if arg_9_0.menu_state == arg_9_0.MENU_STATE_INVALID then
			if arg_9_0:get_occupied_drop_pod_count() > 0 then
				arg_9_0.menu_state = arg_9_0.MENU_STATE_COUNTDOWN
			end
		elseif arg_9_0.menu_state == arg_9_0.MENU_STATE_COUNTDOWN then
			if var_9_5 and arg_9_0:get_occupied_drop_pod_count() > 0 then
				arg_9_0.countdown_timer = var_0_2
			end

			if arg_9_0:get_occupied_drop_pod_count() == 0 then
				arg_9_0.menu_state = arg_9_0.MENU_STATE_INVALID
			else
				arg_9_0.countdown_timer = math.max(arg_9_0.countdown_timer - dt, 0)

				if arg_9_0:get_occupied_drop_pod_count() == #arg_9_0:get_active_players() then
					arg_9_0.countdown_timer = math.min(arg_9_0.countdown_timer, 3)
				end

				if arg_9_0.countdown_timer <= 0 then
					arg_9_0.menu_state = arg_9_0.MENU_STATE_BRIEFING
				end
			end
		end
	end

	function StateMenu.update(self, dt)
		if self.is_server then
			self:update_host(dt)
		end
	end

	function StateMenu.rpc_on_join_request(self, peer)
		accepted_joins[#accepted_joins + 1] = peer
	end

	local lobby = {
		is_host = function()
			return host_peer == me
		end,
		is_valid = function()
			return true
		end,
		members = function()
			return opts.members or { me }
		end
	}

	local env = setmetatable({
		HellBoxLog = function(tag, msg)
			logs[#logs + 1] = tag .. ":" .. tostring(msg)
		end,
		BUILD_ENGINE_HASH = "test_hash",
		Application = {
			time_since_launch = function()
				return now
			end
		},
		QuaternionAux = {
			box_elements = function(_, a, b, c, d)
				return { a, b, c, d }
			end
		},
		Network = {
			peer_id = function()
				return me
			end
		},
		NetworkGlobal = {
			lobby = lobby
		},
		Unit = Unit,
		Actor = Actor,
		Vector3 = Vector3,
		Quaternion = Quaternion,
		EntityAux = EntityAux,
		LuaSettingsManager = LuaSettingsManager,
		LoadoutSettings = LoadoutSettings,
		DropPodComponent = DropPodComponent,
		SeatComponent = SeatComponent,
		StateMenu = StateMenu,
		StateGame = {
			rpc_on_join_request = function(_self, peer)
				accepted_joins[#accepted_joins + 1] = peer
			end
		},
		WorldManager = {
			update = function() end
		}
	}, { __index = _G })
	env._G = env

	local src = load_source(opts.hb_only == true)

	local function run_chunk()
		local chunk = assert(loadstring(src, "hellbox_8p"))
		setfenv(chunk, env)
		local ok, err = pcall(chunk)
		check(ok, "hellbox_8p 加载运行: " .. tostring(err))
	end

	run_chunk()

	-- 构造 4 个出发舱
	local seat_inst = setmetatable({
		hud = {
			draw_interactable = function()
				draw_calls = draw_calls + 1
			end
		},
		trigger_rpc_event_to = function(_, peer, name, ...)
			rpcs_seat[#rpcs_seat + 1] = { peer = peer, name = name, args = { ... } }
		end
	}, { __index = SeatComponent })

	local dp_inst = setmetatable({
		queue_command_master = function(_, unit, comp, msg, val)
			seat_cmds[#seat_cmds + 1] = { unit = unit, comp = comp, msg = msg, val = val }
			if comp == "seat" and msg == "set_enabled" then
				unit.master_components.seat.state.enabled = val
				unit.components.seat.state.enabled = val
			end
		end
	}, { __index = DropPodComponent })

	local pods = {}
	local pod_master_map = {}

	for i = 1, 4 do
		local act_obj = { id = "actor_" .. i, pos = V3(i * 2, 0, 0) }
		local pod = {
			id = "pod_" .. i,
			alive = true,
			owner = host_peer,
			pos = V3(i * 2, 0, 0),
			rot = { fwd = V3(0, 1, 0) }, -- 朝 +Y，所以站在 (x, -2, 0) 面向舱时 (pod - player) = (0, +2, 0), dot = +1 > 0.7
			actors = { act_obj },
			actors_by_name = { c_interact_collision = 0 },
			settings = pod_settings
		}
		local seat_state = {
			enabled = true,
			seated_units = {},
			seat_info = pod_settings.seat_info
		}
		local seat_ctx = { state = seat_state, settings = pod_settings }
		local dp_state = { is_open = true, do_open = true, delay = 0, is_dropped = false, is_disabled = false, dirty = false }
		local dp_ctx = { state = dp_state, settings = pod_settings }

		pod.master_components = { seat = seat_ctx, drop_pod = dp_ctx }
		pod.components = { seat = seat_ctx, drop_pod = dp_ctx }
		-- 模拟原版建 actor_to_seat：2 个座位同一个 actor 时后面的覆盖前面的 → 映射到 2
		seat_inst:reload_master(pod, seat_ctx)

		pods[i] = pod
		pod_master_map[pod] = dp_ctx
	end

	local function make_char(peer, pos)
		return {
			id = "char_" .. peer,
			alive = true,
			owner = peer,
			pos = pos or V3(2, -2, 0),
			components = {
				character = { state = {} },
				health = { state = { is_dead = false } }
			}
		}
	end

	local function make_players(peer_list)
		local list = {}
		for i, p in ipairs(peer_list) do
			list[i] = {
				player_go = {
					exists = function()
						return true
					end,
					owner = function()
						return p
					end
				}
			}
		end
		return list
	end

	local menu = setmetatable({
		is_server = (host_peer == me),
		MENU_STATE_INVALID = 0,
		MENU_STATE_COUNTDOWN = 1,
		MENU_STATE_BRIEFING = 2,
		MENU_STATE_LOADOUT = 3,
		MENU_STATE_START_MISSION = 4,
		menu_state = 0,
		last_menu_state = 0,
		countdown_timer = 30,
		players = {},
		entity_manager = {
			get_master_entities = function(_, name)
				if name == "drop_pod" and host_peer == me then
					return pod_master_map
				end
				return {}
			end
		},
		network_router = {
			transmit_to = function(_, peer, name, ...)
				rpcs_router[#rpcs_router + 1] = { peer = peer, name = name, args = { ... } }
			end
		}
	}, { __index = StateMenu })

	return {
		env = env,
		logs = logs,
		pods = pods,
		pod_master_map = pod_master_map,
		pod_settings = pod_settings,
		pod_seats_raw = pod_seats_raw,
		vehicle_settings = vehicle_settings,
		seat_inst = seat_inst,
		dp_inst = dp_inst,
		menu = menu,
		rpcs_seat = rpcs_seat,
		rpcs_router = rpcs_router,
		seat_cmds = seat_cmds,
		accepted_joins = accepted_joins,
		make_char = make_char,
		make_players = make_players,
		run_chunk = run_chunk,
		set_time = function(t)
			now = t
		end,
		get_time = function()
			return now
		end,
		tick_wm = function()
			env.WorldManager.update(env.WorldManager)
		end,
		get_draw_calls = function()
			return draw_calls
		end,
		reset_draw_calls = function()
			draw_calls = 0
		end,
		set_draw_error = function(v)
			draw_should_error = v
		end,
		set_cmd_error = function(v)
			cmd_should_error = v
		end,
		get_vanilla_dp_calls = function()
			return vanilla_drop_pod_calls
		end,
		reset_vanilla_dp_calls = function()
			vanilla_drop_pod_calls = 0
		end
	}
end

local P = {
	"11000010000001", "11000010000002", "11000010000003", "11000010000004",
	"11000010000005", "11000010000006", "11000010000007", "11000010000008"
}
local OLD_PEER = "11000019999999"

-- ========== 1. 设置表补到 4 个座位、幂等、__protected_table 穿透、1 号座位原样
do
	local h = make_harness({ me = P[1], protected = false })
	local si = h.pod_seats_raw.seat_info
	check(#si == 4, "设置表补到 4 个座位")
	check(si[1].name == "drop_pod" and si[1].attach_node == "j_character_attach" and si[1].enter_time == 3 and si[1].actor == "c_interact_collision", "1 号座位字段原样")
	check(si[2] ~= si[1] and si[2].name == "drop_pod" and si[2].attach_node == "j_character_attach" and si[2].can_interact == si[1].can_interact, "2 号座位浅拷贝自 1 号且含 can_interact")
	check(si[4] ~= si[1] and si[4].name == "drop_pod" and si[4].can_interact == si[1].can_interact, "4 号座位浅拷贝自 1 号且含 can_interact")
	-- 推进 1 秒让 hook_all 再跑一次，验证幂等
	h.set_time(12.0)
	h.tick_wm()
	check(#si == 4, "hook_all 再跑一次仍是 4 个座位（幂等）")

	-- 代理保护表（__protected_table）测试
	local hp = make_harness({ me = P[1], protected = true })
	check(#hp.pod_seats_raw == 4, "带 __protected_table 的设置表同样补到 4 个座位")
	check(hp.pod_seats_raw[2].name == "drop_pod" and hp.pod_seats_raw[4].enter_time == 3, "保护表 2～4 号座位字段完整")
end

-- ========== 2. 全 8 人模式房间：同舱 2 人、第 3 人拒、1 人开着、2 人 2.5 秒关、8 人全进压到 3 秒
do
	local h = make_harness({ me = P[1] })
	for i = 2, 8 do
		h.env.HellBox8P.peers[P[i]] = true
	end
	h.menu.players = h.make_players(P)
	h.menu:update(0.1)

	local pod1 = h.pods[1]
	local ctx1 = pod1.master_components.seat
	check(ctx1.state.actor_to_seat[0] == 4, "前置核对：原版 var_0_3 在 4 座位时把 actor 0 映射到 4")

	local chars = {}
	for i = 1, 8 do
		chars[i] = h.make_char(P[i], V3(2, -2, 0))
	end

	-- 第 1 个人进舱 1 → 应坐 1 号座位
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = chars[1], actor = 0 })
	check(ctx1.state.seated_units[1] == chars[1] and ctx1.state.seated_units[2] == nil, "8 人房第 1 人进舱坐 1 号座位")
	check(ctx1.state.actor_to_seat[0] == 4, "command_master 完后 actor_to_seat 还原")

	-- 舱 1 只有 1 人时，跑 4 秒（超过 2.5 秒）仍保持开着、set_enabled 为 true
	for step = 1, 8 do
		h.set_time(h.get_time() + 0.5)
		h.menu:update(0.5)
		h.dp_inst:update_masters(h.pod_master_map, 0.5)
	end
	check(pod1.master_components.drop_pod.state.is_open == true, "8 人房舱里 1 人时过 4 秒仍开着")
	check(ctx1.state.enabled == true, "8 人房舱里 1 人时 set_enabled 保持 true")

	-- 第 2 个人进舱 1 → 应坐 2 号座位
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = chars[2], actor = 0 })
	check(ctx1.state.seated_units[1] == chars[1] and ctx1.state.seated_units[2] == chars[2], "8 人房第 2 人进舱坐 2 号座位")

	-- 第 3 个人尝试进舱 1 → 被拒（ack false）
	local n_before = #h.rpcs_seat
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = chars[3], actor = 0 })
	local ack = h.rpcs_seat[n_before + 1]
	check(ack and ack.name == "rpc_on_interact_acknowledge" and ack.args[3] == false, "第 3 人进已满舱被拒（ack=false）")
	check(ctx1.state.seated_units[3] == nil, "第 3 人没坐进 3 号座位")

	-- 舱 1 坐满 2 人：2.0 秒时还没关，过 2.5 秒关上
	h.dp_inst:update_masters(h.pod_master_map, 2.0)
	check(pod1.master_components.drop_pod.state.is_open == true, "2 人刚满 2.0 秒还没关")
	h.dp_inst:update_masters(h.pod_master_map, 0.6)
	check(pod1.master_components.drop_pod.state.is_open == false, "2 人坐满过 2.5 秒关上")
	check(ctx1.state.enabled == false, "舱关上后 set_enabled 变 false")

	-- 剩下 3 个舱各坐 2 人 → 8 人全进 → 倒计时压到 3 秒
	for p_idx = 2, 4 do
		local pod = h.pods[p_idx]
		local ctx = pod.master_components.seat
		h.seat_inst:command_master(pod, ctx, "interact", { interactor = chars[p_idx * 2 - 1], actor = 0 })
		h.seat_inst:command_master(pod, ctx, "interact", { interactor = chars[p_idx * 2], actor = 0 })
	end
	check(h.menu:get_occupied_drop_pod_count() == 8, "4 个舱各 2 人后 get_occupied_drop_pod_count == 8")
	h.menu.countdown_timer = 25
	h.menu.menu_state = h.menu.MENU_STATE_COUNTDOWN
	h.menu.last_menu_state = h.menu.MENU_STATE_COUNTDOWN
	h.set_time(h.get_time() + 0.1)
	h.menu:update(0.1)
	check(h.menu.countdown_timer <= 3, "8 人全进后原版倒计时被压到 3 秒（实得 " .. tostring(h.menu.countdown_timer) .. "）")
end

-- ========== 3. 房里有原版玩家：第 1 人必坐 1 号、第 2 人被拒、1 人就关
do
	local h = make_harness({ me = P[1] })
	h.env.HellBox8P.peers[P[2]] = true
	h.menu.players = h.make_players({ P[1], P[2], OLD_PEER })
	h.menu:update(0.1)

	local pod1 = h.pods[1]
	local ctx1 = pod1.master_components.seat
	local c1 = h.make_char(P[1])
	local c2 = h.make_char(P[2])

	check(ctx1.state.actor_to_seat[0] == 4, "有原版玩家前 actor_to_seat 原值仍是 4")
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = c1, actor = 0 })
	check(ctx1.state.seated_units[1] == c1 and ctx1.state.seated_units[2] == nil, "房里有原版玩家时第 1 人坐 1 号座位（绝不坐 2 号）")

	local n_before = #h.rpcs_seat
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = c2, actor = 0 })
	local ack = h.rpcs_seat[n_before + 1]
	check(ack and ack.name == "rpc_on_interact_acknowledge" and ack.args[3] == false, "房里有原版玩家时第 2 人进同舱被拒")
	check(ctx1.state.seated_units[2] == nil, "2 号座位保持空")

	h.reset_vanilla_dp_calls()
	h.dp_inst:update_masters(h.pod_master_map, 2.6)
	check(h.get_vanilla_dp_calls() == 1, "房里有原版玩家时 DropPodComponent.update_masters 直接走原版")
	check(pod1.master_components.drop_pod.state.is_open == false, "房里有原版玩家时 1 人过 2.5 秒就关舱")
end

-- ========== 4. 1 号座位人出舱、2 号还有人：下一个人坐 1 号（5 人自适应为每舱 2 人）
do
	local h = make_harness({ me = P[1] })
	for i = 2, 5 do
		h.env.HellBox8P.peers[P[i]] = true
	end
	h.menu.players = h.make_players({ P[1], P[2], P[3], P[4], P[5] })
	h.menu:update(0.1)

	local pod1 = h.pods[1]
	local ctx1 = pod1.master_components.seat
	local c1, c2, c3 = h.make_char(P[1]), h.make_char(P[2]), h.make_char(P[3])

	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = c1, actor = 0 })
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = c2, actor = 0 })
	ctx1.state.seated_units[1] = nil -- 1 号出来，2 号还在
	h.seat_inst:command_master(pod1, ctx1, "interact", { interactor = c3, actor = 0 })
	check(ctx1.state.seated_units[1] == c3 and ctx1.state.seated_units[2] == c2, "1 号出舱、2 号有人时，下一个人补进 1 号座位")
end

-- ========== 5. 所有在场人都进舱（5 人：2+2+1）→ 1 人的舱也关；BRIEFING 后有人的舱都关、空舱保持开
do
	local h = make_harness({ me = P[1] })
	for i = 2, 5 do
		h.env.HellBox8P.peers[P[i]] = true
	end
	h.menu.players = h.make_players({ P[1], P[2], P[3], P[4], P[5] })
	h.menu:update(0.1)

	local cs = {}
	for i = 1, 5 do
		cs[i] = h.make_char(P[i])
	end
	h.seat_inst:command_master(h.pods[1], h.pods[1].master_components.seat, "interact", { interactor = cs[1], actor = 0 })
	h.seat_inst:command_master(h.pods[1], h.pods[1].master_components.seat, "interact", { interactor = cs[2], actor = 0 })
	h.seat_inst:command_master(h.pods[2], h.pods[2].master_components.seat, "interact", { interactor = cs[3], actor = 0 })
	h.seat_inst:command_master(h.pods[2], h.pods[2].master_components.seat, "interact", { interactor = cs[4], actor = 0 })
	h.seat_inst:command_master(h.pods[3], h.pods[3].master_components.seat, "interact", { interactor = cs[5], actor = 0 })

	h.set_time(h.get_time() + 0.1)
	h.menu:update(0.1)
	check(h.env.HellBox8P.pod.close_all == true, "5 人全部进舱（2+2+1）时 close_all 为真")
	h.dp_inst:update_masters(h.pod_master_map, 2.6)
	check(h.pods[1].master_components.drop_pod.state.is_open == false, "2 人舱关上")
	check(h.pods[3].master_components.drop_pod.state.is_open == false, "全员进舱后 1 人的舱也关上")
	check(h.pods[4].master_components.drop_pod.state.is_open == true, "空舱保持开着（不随出发 drop）")

	-- BRIEFING 阶段即使有人没进舱，有人的舱也要关
	local h2 = make_harness({ me = P[1] })
	for i = 2, 5 do
		h2.env.HellBox8P.peers[P[i]] = true
	end
	h2.menu.players = h2.make_players({ P[1], P[2], P[3], P[4], P[5] })
	h2.menu:update(0.1)
	h2.seat_inst:command_master(h2.pods[1], h2.pods[1].master_components.seat, "interact", { interactor = h2.make_char(P[1]), actor = 0 })
	h2.menu.menu_state = h2.menu.MENU_STATE_BRIEFING
	h2.set_time(h2.get_time() + 0.1)
	h2.menu:update(0.1)
	check(h2.env.HellBox8P.pod.close_all == true, "进入 BRIEFING 后 close_all 为真")
	h2.dp_inst:update_masters(h2.pod_master_map, 2.6)
	check(h2.pods[1].master_components.drop_pod.state.is_open == false, "BRIEFING 后 1 人舱关上")
	check(h2.pods[2].master_components.drop_pod.state.is_open == true, "BRIEFING 后空舱仍开着")
end

-- ========== 6. 客机 can_interact（含 setup_slave 时序与朝向判断；5 人自适应每舱 2 人）
do
	local h = make_harness({ me = P[2], host_peer = P[1] })
	-- 客机通过 hb8p 名单认得 P[1]、P[3..5]
	for _, idx in ipairs({ 1, 3, 4, 5 }) do
		h.env.HellBox8P.tails[P[idx]:sub(-6)] = true
	end
	h.menu.players = h.make_players({ P[1], P[2], P[3], P[4], P[5] })
	h.menu:update(0.1)

	-- 模拟原版 setup_slave：调用 reload_slave 时 state.seat_info 还是 nil！
	local pod1 = h.pods[1]
	local slave_state = { enabled = true, seated_units = {} }
	local slave_ctx = { state = slave_state, settings = h.pod_settings }
	h.seat_inst:setup_slave(pod1, slave_ctx)

	local act = pod1.actors[1]
	local facing_player = h.make_char(P[2], V3(2, -2, 0)) -- pod 在 (2,0,0) 朝 +Y，人在 (2,-2,0) 面向舱
	local back_player = h.make_char(P[2], V3(2, 2, 0)) -- 人在舱后面（背对），dot = -1 < 0.7

	-- 1 号有人 2 号空 → 面向 true，背对 false
	slave_state.seated_units[1] = h.make_char(P[1])
	check(slave_state.can_interact(facing_player, act) == true, "客机 8 人房 1 号有人 2 号空且面向舱 → can_interact=true")
	check(slave_state.can_interact(back_player, act) == false, "客机背对舱 → 原版朝向判断仍生效返回 false")

	-- 两个都满 → false
	slave_state.seated_units[2] = h.make_char(P[3])
	check(slave_state.can_interact(facing_player, act) == false, "客机两个座位都满 → can_interact=false")

	-- 1 号空 2 号有人 → true
	slave_state.seated_units[1] = nil
	check(slave_state.can_interact(facing_player, act) == true, "客机 1 号空 2 号有人 → can_interact=true")

	-- 房里有原版玩家时，1 号有人 2 号空 → false
	slave_state.seated_units[1] = h.make_char(P[1])
	slave_state.seated_units[2] = nil
	h.menu.players = h.make_players({ P[1], P[2], OLD_PEER })
	h.set_time(h.get_time() + 0.1)
	h.menu:update(0.1)
	check(slave_state.can_interact(facing_player, act) == false, "客机有原版玩家时 1 号有人 → can_interact=false")
end

-- ========== 7. draw_ui 绘制次数、还原与异常安全；command_master 抛错还原 actor_to_seat（5 人房每舱 2 人）
do
	local h = make_harness({ me = P[1] })
	for i = 2, 5 do
		h.env.HellBox8P.peers[P[i]] = true
	end
	h.menu.players = h.make_players({ P[1], P[2], P[3], P[4], P[5] })
	h.menu:update(0.1)

	local pod1 = h.pods[1]
	local ctx1 = pod1.master_components.seat
	local orig_info = ctx1.state.seat_info
	local orig_units = ctx1.state.seated_units

	-- 空舱 → 只画 1 次（不是 2 次）
	h.reset_draw_calls()
	h.seat_inst:draw_ui({ pod1, ctx1 }, 0.016, 1)
	check(h.get_draw_calls() == 1, "空舱 draw_ui 只画 1 次提示")
	check(ctx1.state.seat_info == orig_info and ctx1.state.seated_units == orig_units, "空舱 draw_ui 完后 seat_info/seated_units 还原")

	-- 1 号有人 2 号空 → 仍画 1 次
	ctx1.state.seated_units[1] = h.make_char(P[1])
	h.reset_draw_calls()
	h.seat_inst:draw_ui({ pod1, ctx1 }, 0.016, 1)
	check(h.get_draw_calls() == 1, "1 号有人 2 号空时 draw_ui 画 1 次提示")
	check(ctx1.state.seat_info == orig_info and ctx1.state.seated_units == orig_units, "半满 draw_ui 完后还原")

	-- 2 个都满 → 0 次
	ctx1.state.seated_units[2] = h.make_char(P[2])
	h.reset_draw_calls()
	h.seat_inst:draw_ui({ pod1, ctx1 }, 0.016, 1)
	check(h.get_draw_calls() == 0, "满舱 draw_ui 画 0 次提示")

	-- 原版 draw_ui 抛错时先还原再抛错
	ctx1.state.seated_units[2] = nil
	h.set_draw_error(true)
	local ok_draw, err_draw = pcall(h.seat_inst.draw_ui, h.seat_inst, { pod1, ctx1 }, 0.016, 1)
	h.set_draw_error(false)
	check(not ok_draw and tostring(err_draw):find("simulated draw_ui error", 1, true) ~= nil, "draw_ui 原版抛错正确向上抛出")
	check(ctx1.state.seat_info == orig_info and ctx1.state.seated_units == orig_units, "draw_ui 原版抛错后 seat_info/seated_units 仍还原")

	-- command_master 原版抛错时还原 actor_to_seat
	ctx1.state.seated_units[1] = nil
	ctx1.state.actor_to_seat[0] = 2
	h.set_cmd_error(true)
	local ok_cmd, err_cmd = pcall(h.seat_inst.command_master, h.seat_inst, pod1, ctx1, "interact", { interactor = h.make_char(P[1]), actor = 0 })
	h.set_cmd_error(false)
	check(not ok_cmd and tostring(err_cmd):find("simulated command_master error", 1, true) ~= nil, "command_master 原版抛错正确向上抛出")
	check(ctx1.state.actor_to_seat[0] == 2, "command_master 原版抛错后 actor_to_seat 仍还原")

	-- 非出发舱单位（载具）不被干扰
	local veh = {
		id = "veh_1",
		alive = true,
		actors = { { id = "v_act", pos = V3(0, 0, 0) } },
		actors_by_name = { c_driver = 0 },
		settings = h.vehicle_settings
	}
	local v_ctx = { state = { enabled = true, seat_info = h.vehicle_settings.seat_info, seated_units = {}, actor_to_seat = { [0] = 1 } }, settings = h.vehicle_settings }
	h.reset_draw_calls()
	h.seat_inst:draw_ui({ veh, v_ctx }, 0.016, 1)
	check(h.get_draw_calls() == 1 and #h.vehicle_settings.seat_info == 1, "非出发舱（载具）座位表不被改、draw_ui 正常")
end

-- ========== 8. 进房规则：HB_ONLY 开/关、2 号座位有人拒原版、离开飞船过期后允许原版
do
	-- 8a. HB_ONLY 开启
	local ho = make_harness({ me = P[1], hb_only = true })
	ho.menu.players = ho.make_players({ P[1] })
	ho.menu:update(0.1)

	ho.menu:rpc_on_join_request(OLD_PEER, "gh", "vanilla_eh", "np", 1)
	check(#ho.accepted_joins == 0 and #ho.rpcs_router == 1 and ho.rpcs_router[1].name == "rpc_on_join_denied", "HB_ONLY 开启时原版申请被拒")

	ho.menu:rpc_on_join_request(P[2], "gh", "eh|hb8", "np", 1)
	check(#ho.accepted_joins == 1 and ho.accepted_joins[1] == P[2], "HB_ONLY 开启时开了 8 人模式的照进")

	local saw_only_log = false
	for _, line in ipairs(ho.logs) do
		if line:find("hellbox only", 1, true) then
			saw_only_log = true
		end
	end
	check(saw_only_log, "HB_ONLY 开启时启动日志带 hellbox only")

	-- 8b. HB_ONLY 关闭
	local hf = make_harness({ me = P[1], hb_only = false })
	hf.env.HellBox8P.peers[P[2]] = true
	hf.menu.players = hf.make_players({ P[1], P[2] })
	hf.menu:update(0.1)

	-- 没人坐 2 号座位且 ≤4 人 → 原版能进
	hf.menu:rpc_on_join_request(OLD_PEER, "gh", "vanilla_eh", "np", 1)
	check(#hf.accepted_joins == 1 and hf.accepted_joins[1] == OLD_PEER, "HB_ONLY 关且 2 号座没人且 <=4 人时原版能进")

	-- 有人坐 2 号座位 → 原版被拒（reason=pod_busy）
	hf.pods[1].master_components.seat.state.seated_units[1] = hf.make_char(P[1])
	hf.pods[1].master_components.seat.state.seated_units[2] = hf.make_char(P[2])
	hf.set_time(hf.get_time() + 0.1)
	hf.menu:update(0.1)
	check(hf.env.HellBox8P.pod.extra_busy == true, "有人坐 2 号座位时 extra_busy == true")

	local denied_before = #hf.rpcs_router
	hf.menu:rpc_on_join_request(OLD_PEER, "gh", "vanilla_eh", "np", 1)
	check(#hf.accepted_joins == 1 and #hf.rpcs_router == denied_before + 1, "有人坐 2 号座位时原版进房被拒")

	local saw_pod_busy = false
	for _, line in ipairs(hf.logs) do
		if line:find("reason=pod_busy", 1, true) then
			saw_pod_busy = true
		end
	end
	check(saw_pod_busy, "因 2 号座位有人拒原版时日志写清 reason=pod_busy")
	-- 2026-12-04 批次 0d 用户定：出发舱座位占满被拒提示「房间已满」
	local pb = hf.rpcs_router[#hf.rpcs_router]
	check(pb and pb.name == "rpc_on_join_denied" and pb.args[1] == "network_join_denied_game_full",
		"出发舱座位有人拒原版发 game_full（房间已满）: " .. tostring(pb and pb.args[1]))

	-- 离开飞船（StateMenu.update 停跑超过 POD_STALE）后在 StateGame 收到原版进房申请 → 不应被陈旧 extra_busy 误拒
	hf.set_time(hf.get_time() + 2.0)
	local game_st = setmetatable({ players = hf.make_players({ P[1], P[2] }), network_router = hf.menu.network_router }, { __index = hf.env.StateGame })
	game_st:rpc_on_join_request(OLD_PEER, "gh", "vanilla_eh", "np", 1)
	check(#hf.accepted_joins == 2 and hf.accepted_joins[2] == OLD_PEER, "离开飞船规则过期后陈旧 extra_busy 不误拒原版进房")
end

-- ========== 9. 有原版玩家时 2 号座位有人 → 请他出来，1 秒内不重发，超过 1 秒重发
do
	local h = make_harness({ me = P[1] })
	h.env.HellBox8P.peers[P[2]] = true
	h.menu.players = h.make_players({ P[1], P[2] })
	h.menu:update(0.1)

	local c2 = h.make_char(P[2])
	h.pods[1].master_components.seat.state.seated_units[1] = h.make_char(P[1])
	h.pods[1].master_components.seat.state.seated_units[2] = c2

	-- 原版玩家进房了
	h.menu.players = h.make_players({ P[1], P[2], OLD_PEER })
	h.set_time(20.0)
	h.menu:update(0.1)
	check(#h.rpcs_router == 1 and h.rpcs_router[1].name == "rpc_on_want_to_exit_seat" and h.rpcs_router[1].args[1] == h.pods[1] and h.rpcs_router[1].args[2] == c2 and h.rpcs_router[1].args[3] == false, "有原版玩家且 2 号座有人时房主发 rpc_on_want_to_exit_seat")

	-- 0.5 秒后再更新，不重发
	h.set_time(20.5)
	h.menu:update(0.5)
	check(#h.rpcs_router == 1, "1 秒内不重复发 rpc_on_want_to_exit_seat")

	-- 1.1 秒后他还在 2 号座位，重发一轮
	h.set_time(21.1)
	h.menu:update(0.6)
	check(#h.rpcs_router == 2, "超过 1 秒仍在 2 号座位时重发 rpc_on_want_to_exit_seat")
end

-- ========== 10. 规则过期：StateMenu.update 超过 POD_STALE 没跑 → 回每舱 1 人（update_masters 走原版）
do
	local h = make_harness({ me = P[1] })
	for i = 2, 5 do
		h.env.HellBox8P.peers[P[i]] = true
	end
	h.menu.players = h.make_players({ P[1], P[2], P[3], P[4], P[5] })
	h.set_time(30.0)
	h.menu:update(0.1)

	local pod1 = h.pods[1]
	local ctx1 = pod1.master_components.seat
	ctx1.state.seated_units[1] = h.make_char(P[1])

	-- 未过期（+0.5s）：update_masters 走我们的 2 人逻辑，不走原版
	h.set_time(30.5)
	h.reset_vanilla_dp_calls()
	h.dp_inst:update_masters(h.pod_master_map, 0.5)
	check(h.get_vanilla_dp_calls() == 0 and pod1.master_components.drop_pod.state.is_open == true, "未过期时走 2 人逻辑，1 人舱不关")

	-- 超过 POD_STALE（+1.5s 未跑 StateMenu.update）：回到每舱 1 人，update_masters 走原版
	h.set_time(31.5)
	h.reset_vanilla_dp_calls()
	h.dp_inst:update_masters(h.pod_master_map, 2.6)
	check(h.get_vanilla_dp_calls() == 1 and pod1.master_components.drop_pod.state.is_open == false, "规则过期后回每舱 1 人，update_masters 走原版且 1 人关舱")
end

-- ========== 11. 13 人自适应出发舱（1～4 人 1/舱、5～8 人 2/舱、9～12 人 3/舱、13 人 4/舱）与老版 8 人降级请出
do
	local P13 = {}
	for i = 1, 13 do
		P13[i] = string.format("1100001300%04x", i)
	end
	local LEGACY8 = "11000018008888"

	local h = make_harness({ me = P13[1] })
	for i = 2, 13 do
		h.env.HellBox8P.peer_cap[P13[i]] = 13
		h.env.HellBox8P.peers[P13[i]] = true
	end

	-- 4 人 → cap=1
	h.menu.players = h.make_players({ P13[1], P13[2], P13[3], P13[4] })
	h.menu:update(0.1)
	check(h.env.HellBox8P.pod.cap == 1, "4 人全员新版时自适应 cap == 1")

	-- 8 人 → cap=2
	h.menu.players = h.make_players({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], P13[8] })
	h.menu:update(0.1)
	check(h.env.HellBox8P.pod.cap == 2, "8 人全员新版时自适应 cap == 2")

	-- 12 人 → cap=3（3 × 4）
	local list12 = {}
	for i = 1, 12 do list12[i] = P13[i] end
	h.menu.players = h.make_players(list12)
	h.menu:update(0.1)
	check(h.env.HellBox8P.pod.cap == 3, "12 人全员新版时自适应 cap == 3（3x4）")

	-- 13 人 → cap=4（最多 4 人/舱，全部 13 人能进舱并触发 3 秒倒计时）
	h.menu.players = h.make_players(P13)
	h.menu:update(0.1)
	check(h.env.HellBox8P.pod.cap == 4, "13 人全员新版时自适应 cap == 4")

	local chars13 = {}
	for i = 1, 13 do chars13[i] = h.make_char(P13[i]) end
	-- 1 号舱坐 4 人，2～4 号舱各坐 3 人 = 13 人
	for k = 1, 4 do
		h.seat_inst:command_master(h.pods[1], h.pods[1].master_components.seat, "interact", { interactor = chars13[k], actor = 0 })
	end
	for p_idx = 2, 4 do
		for k = 1, 3 do
			local idx = 4 + (p_idx - 2) * 3 + k
			h.seat_inst:command_master(h.pods[p_idx], h.pods[p_idx].master_components.seat, "interact", { interactor = chars13[idx], actor = 0 })
		end
	end
	check(h.menu:get_occupied_drop_pod_count() == 13, "13 人全部进舱（4+3+3+3）计数 == 13")
	h.menu.countdown_timer = 25
	h.menu.menu_state = h.menu.MENU_STATE_COUNTDOWN
	h.menu.last_menu_state = h.menu.MENU_STATE_COUNTDOWN
	h.set_time(h.get_time() + 0.1)
	h.menu:update(0.1)
	check(h.menu.countdown_timer <= 3, "13 人全进后原版倒计时压到 3 秒")
	check(h.env.HellBox8P.pod.close_all == true, "13 人全进后 close_all 为真")

	-- 老版 8 人客户端试图进有 3/4 号座有人坐的飞船 → 被拒（reason=pod_busy）
	local denied_n = #h.rpcs_router
	h.menu:rpc_on_join_request(LEGACY8, "gh", "eh|hb8", "np", 1)
	check(#h.rpcs_router == denied_n + 1, "3/4 号座有人时拒绝老版 8 人客户端")
	local pb8 = h.rpcs_router[#h.rpcs_router]
	check(pb8 and pb8.name == "rpc_on_join_denied" and pb8.args[1] == "network_join_denied_game_full",
		"3/4 号座有人拒老版 8 人客户端发 game_full（批次 0d）: " .. tostring(pb8 and pb8.args[1]))

	-- 房里有老版 8 人玩家时，safe_cap 降到 2，请出 3、4 号座位的人
	h.env.HellBox8P.peer_cap[LEGACY8] = 8
	h.env.HellBox8P.peers[LEGACY8] = true
	h.menu.players = h.make_players({ P13[1], P13[2], P13[3], P13[4], P13[5], P13[6], P13[7], LEGACY8 })
	local kick_before = #h.rpcs_router
	h.set_time(h.get_time() + 2.0)
	h.menu:update(0.1)
	check(h.env.HellBox8P.pod.safe_cap == 2 and h.env.HellBox8P.pod.cap == 2, "有老版 8 人玩家时出发舱安全上限降为 2")
	check(#h.rpcs_router > kick_before, "有老版 8 人玩家时请出 3～4 号座位的玩家")
end

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
