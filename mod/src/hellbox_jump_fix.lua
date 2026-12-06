-- [hellbox jump fix] 跳包可靠性修复（2026-11-29）：
-- 1) 分屏模式（CameraCTRL）下原版 CharacterStateJump 调 CameraManager:is_position_inside_frustum 检查落点，
--    该函数直接走共享团队镜头 self.viewport，导致离开队友视野时跳包永远判定落点在屏外而跳不起来。
--    改为用 CameraManager:world_to_viewport（分屏时已自动走本机个人镜头 display，非分屏等同原版）。
-- 2) 修复原版在发射线前漏写 waiting_for_jump_raycast = true 的漏洞：原版在回调返回前每帧重复发射线，
--    遇到障碍或帧率波动会把 jump_distance 连续扣减到 < 4 直接取消起跳（加 0.35s 超时兜底防卡死）。
-- 3) 落点 Z 轴高度限制原版写死在 (-0.5, 0.5) 绝对高度，斜坡/台阶/起伏地形极易拒跳；
--    改为以起跳点高度为基准的相对容差（±1.25m，且限制在 [-1.5, 2.5] 防跳入深坑），并保留 Unit.mover_fits_at 碰撞校验。
do
	local G = HellBoxJumpFix or {}

	HellBoxJumpFix = G

	local MAX_DIST = 12
	local MIN_DIST = 4
	local CHECK_Z = 4
	local AIR_TIME = 1.4
	local LAND_TIME = 0.4
	local ST_SHIELD = 1
	local ST_DIST = 2
	local ST_TARGET = 3
	local ST_AIR = 4
	local ST_LAND = 5
	local RAY_TIMEOUT = 0.35

	local function get_max_dist()
		local ctl = rawget(_G, "HellBoxControls")
		if type(ctl) == "table" and type(ctl.jump_max_dist) == "function" then
			local ok, v = pcall(ctl.jump_max_dist)
			if ok and type(v) == "number" and v >= MIN_DIST and v <= 40 then
				return v
			end
		end
		return MAX_DIST
	end

	local function get_air_time()
		local ctl = rawget(_G, "HellBoxControls")
		if type(ctl) == "table" and type(ctl.jump_air_time) == "function" then
			local ok, v = pcall(ctl.jump_air_time)
			if ok and type(v) == "number" and v >= 0.2 and v <= 5.0 then
				return v
			end
		end
		return AIR_TIME
	end

	local function is_split_screen_active()
		local hp = rawget(_G, "HellBoxPlay")

		if type(hp) == "table" and type(hp.split_on) == "function" then
			local ok, on = pcall(hp.split_on)

			if ok and on == true then
				return true
			end
		end

		local gate = rawget(_G, "HellBoxRoomGate")

		if type(gate) == "table" and type(gate.host_camera_mode) == "function" then
			local ok, mode = pcall(gate.host_camera_mode)

			if ok and type(mode) == "number" and mode > 0 then
				return true
			end
		end

		local bridge = rawget(_G, "CameraCTRLBridge")

		if type(bridge) == "table" and bridge.active == true then
			return true
		end

		return false
	end

	local function unit_scale_of(unit)
		local cm = rawget(_G, "CustomModifiersMod")
		local tbl = type(cm) == "table" and cm.scaled_units
		local sc = type(tbl) == "table" and tbl[unit]

		if type(sc) == "number" and sc == sc and sc > 0 then
			return sc
		end

		return 1.0
	end

	local function inside_visible_screen(pos)
		-- 分屏模式（CameraCTRL）无全队共享单屏边界；一旦离开同屏状态，world_to_viewport / get_viewport 会因分屏钩子持续误判屏外导致永远拒跳。
		-- 地面高度射线、障碍距离射线与 Unit.mover_fits_at 仍完整校验可行走落点与碰撞。
		if is_split_screen_active() then
			return true
		end

		local cm = rawget(_G, "CameraManager")

		if type(cm) ~= "table" then
			return true
		end

		if type(cm.world_to_viewport) == "function" then
			local ok, p = pcall(cm.world_to_viewport, cm, pos)

			if ok and p then
				if p.z <= 0 then
					return false
				end

				local w, h

				if type(cm.get_viewport) == "function" then
					local ok_v, vp = pcall(cm.get_viewport, cm)

					if ok_v and vp and type(vp.window) == "function" then
						local ok_w, vw, vh = pcall(vp.window, vp)

						if ok_w and vw and vh and vw > 0 and vh > 0 then
							w, h = vw, vh
						end
					end
				end

				if not (w and h) and type(cm.screen_resolution) == "table" then
					w, h = cm.screen_resolution.width, cm.screen_resolution.height
				end

				if w and h then
					return p.x >= 0 and p.x <= w and p.y >= 0 and p.y <= h
				end
			end
		end

		if type(cm.is_position_inside_frustum) == "function" then
			local ok, inside = pcall(cm.is_position_inside_frustum, cm, pos)

			if ok then
				return inside == true
			end
		end

		return true
	end

	G._is_split_screen_active = is_split_screen_active
	G._inside_visible_screen = inside_visible_screen

	local function install()
		local csj = rawget(_G, "CharacterStateJump")

		if type(csj) ~= "table" or rawget(csj, "_hb_jump_fix") then
			return
		end

		local orig_enter = csj.on_enter
		local orig_update = csj.update
		local orig_exit = csj.on_exit

		local function hb_alive()
			local a = rawget(_G, "HellBoxAlive")

			return not (type(a) == "table" and type(a.off) == "function" and a.off())
		end

		function csj.on_enter(unit, ctx, prev_state, dt, comp)
			local st = ctx.state

			if not hb_alive() and type(orig_enter) == "function" then
				st._hb_jump_active = nil

				return orig_enter(unit, ctx, prev_state, dt, comp)
			end

			st._hb_jump_active = true
			st.wanted_move_speed = 0
			CharacterSubstateMachine.change_state(unit, ctx, CharacterSubstateIdle)

			local move = Vector3Aux.unbox(st.mover_state.movement)

			if Vector3.length_squared(move) > 0.0001 then
				Unit.set_local_rotation(unit, 0, Quaternion.look(move))
			end

			st.jump_timer = 0
			st.jump_state = ST_SHIELD
			st.waiting_for_jump_raycast = false
			st.jump_raycast_wait_t = 0
			st.jump_distance = nil
			st.jump_target = nil
			st._hb_jump_max_dist = get_max_dist()
			st._hb_jump_air_time = get_air_time()

			local start_pos = Unit.world_position(unit, 0)
			local origin_z = start_pos and start_pos.z or 0
			local z_min = math.max(-1.5, math.min(-0.5, origin_z - 1.25))
			local z_max = math.min(2.5, math.max(0.5, origin_z + 1.25))

			st.jump_origin_z = origin_z

			local world = WorldManager:get_world_proxy("game_world"):get_world()
			local pw = World.physics_world(world)
			local weak_st = weak_reference(st)

			local function dist_cb(hit, _pos, dist)
				local s = weak_st.value

				if not s then
					return
				end

				s.waiting_for_jump_raycast = false
				s.jump_raycast_wait_t = 0
				s.jump_distance = hit and dist or (s._hb_jump_max_dist or MAX_DIST)
			end

			local function target_cb(hit, hit_pos, _dist, _norm, actor)
				local s = weak_st.value

				if not s or not Unit.alive(unit) then
					return
				end

				s.waiting_for_jump_raycast = false
				s.jump_raycast_wait_t = 0

				if hit and actor then
					if hit_pos.z > z_min and hit_pos.z < z_max and inside_visible_screen(hit_pos) then
						local p = hit_pos
						local fits = Unit.mover_fits_at(unit, 1, p)
						local steps = 0

						while not fits do
							p = p + Vector3(0, 0, 0.1)
							steps = steps + 1

							if steps <= 25 and p.z > z_min and p.z < z_max then
								fits = Unit.mover_fits_at(unit, 1, p)
							else
								s.jump_distance = (s.jump_distance or MIN_DIST) - 1

								return
							end
						end

						s.jump_target = Vector3Aux.box({ x = 0, y = 0, z = 0 }, p)
					else
						s.jump_distance = (s.jump_distance or MIN_DIST) - 1
					end
				else
					local upos = Unit.world_position(unit, 0)
					local urot = Unit.world_rotation(unit, 0)
					local cand = upos + Quaternion.forward(urot) * (s.jump_distance or s._hb_jump_max_dist or MAX_DIST)

					if Unit.mover_fits_at(unit, 1, cand) and inside_visible_screen(cand) then
						s.jump_target = Vector3Aux.box({ x = 0, y = 0, z = 0 }, cand)
					else
						s.jump_distance = (s.jump_distance or MIN_DIST) - 1
					end
				end
			end

			st.distance_check_raycast = PhysicsWorld.make_raycast(pw, dist_cb, "closest", "collision_filter", "default")
			st.jump_raycast = PhysicsWorld.make_raycast(pw, target_cb, "closest", "collision_filter", "default")
			EntityAux.queue_command_master(unit, "interactor", "set_enabled", false)
		end

		function csj.update(unit, ctx, dt, comp)
			if not ctx.state._hb_jump_active and type(orig_update) == "function" then
				return orig_update(unit, ctx, dt, comp)
			end

			if comp:handle_health_status_change(unit, ctx) then
				return
			end

			local st = ctx.state

			if Unit.alive(st.current_seat_unit) or Unit.alive(st.current_carry_unit) then
				CharacterStateMachine.change_state(unit, ctx, CharacterStateIdle)

				return
			end

			if st.waiting_for_jump_raycast then
				st.jump_raycast_wait_t = (st.jump_raycast_wait_t or 0) + (dt or 0)

				if st.jump_raycast_wait_t >= RAY_TIMEOUT then
					st.waiting_for_jump_raycast = false
					st.jump_raycast_wait_t = 0
				end
			end

			local changed = st.jump_state ~= st.previous_jump_state

			st.previous_jump_state = st.jump_state

			if st.jump_state == ST_SHIELD then
				local shields = comp.entity_manager:get_slave_entities("shield")

				for su, sdata in pairs(shields) do
					if sdata.settings.shield_info.shape == "sphere" then
						local rad = sdata.settings.unit_radius

						if rad then
							local p1 = Unit.world_position(unit, 0)
							local p2 = Unit.world_position(su, 0)

							if rad >= Vector3.distance(p1, p2) then
								if EntityAux.has_component(unit, "customization") then
									comp:queue_command_master(unit, "customization", "communication_event", "can_not_jump")
								end

								CharacterStateMachine.change_state(unit, ctx, CharacterStateIdle)

								return
							end
						end
					end
				end

				st.jump_state = ST_DIST
			elseif st.jump_state == ST_DIST then
				if not st.waiting_for_jump_raycast and not st.jump_distance then
					local p = Unit.world_position(unit, 0)
					local fwd = Quaternion.forward(Unit.world_rotation(unit, 0))
					local max_dist = st._hb_jump_max_dist or MAX_DIST
					local sc = unit_scale_of(unit)
					local check_z = CHECK_Z
					local ray_start = p
					local ray_len = max_dist

					if sc > 1.05 then
						check_z = math.max(CHECK_Z, 2.5 * sc)

						local fwd_off = math.min(2.0, 0.5 * sc)

						ray_start = p + fwd * fwd_off
						ray_len = math.max(MIN_DIST, max_dist - fwd_off)
					end

					st.waiting_for_jump_raycast = true
					st.jump_raycast_wait_t = 0
					st.distance_check_raycast:cast(ray_start + Vector3(0, 0, check_z), fwd, ray_len)
				elseif st.jump_distance then
					if st.jump_distance < MIN_DIST then
						if EntityAux.has_component(unit, "customization") then
							comp:queue_command_master(unit, "customization", "communication_event", "can_not_jump")
						end

						CharacterStateMachine.change_state(unit, ctx, CharacterStateIdle)

						return
					else
						st.jump_state = ST_TARGET

						return
					end
				end
			elseif st.jump_state == ST_TARGET then
				if not st.waiting_for_jump_raycast and (st.jump_distance or 0) < MIN_DIST then
					if EntityAux.has_component(unit, "customization") then
						comp:queue_command_master(unit, "customization", "communication_event", "can_not_jump")
					end

					CharacterStateMachine.change_state(unit, ctx, CharacterStateIdle)

					return
				elseif not st.waiting_for_jump_raycast and not st.jump_target then
					local p = Unit.world_position(unit, 0)
					local delta = Quaternion.forward(Unit.world_rotation(unit, 0)) * st.jump_distance

					st.waiting_for_jump_raycast = true
					st.jump_raycast_wait_t = 0
					st.jump_raycast:cast(Vector3(p.x + delta.x, p.y + delta.y, 50), Vector3(0, 0, -1), 150)
				elseif st.jump_target then
					local air_time = st._hb_jump_air_time or AIR_TIME
					local max_dist = st._hb_jump_max_dist or MAX_DIST
					local fuel_dist = (max_dist > MAX_DIST) and (st.jump_distance * (MAX_DIST / max_dist)) or st.jump_distance

					st.jump_state = ST_AIR
					st.jump_timer = air_time
					st.jump_start_position = Vector3Aux.box({ x = 0, y = 0, z = 0 }, Unit.world_position(unit, 0))
					CharacterStateMachine.animation_event(unit, "jumppack_jump")
					st.collision_enabled = false
					EntityAux.queue_command_master(unit, "health", "dodge", true)
					EntityAux.queue_command_master(unit, "mover", "ignore_slow", true)
					EntityAux.queue_command_master(unit, "mover", "mover_collisions", false)
					EntityAux.queue_command_master(unit, "inventory", "jumped", fuel_dist)

					if EntityAux.has_component(unit, "customization") then
						comp:queue_command_master(unit, "customization", "communication_event", "jumping")
					end

					return
				end
			elseif st.jump_state == ST_AIR then
				st.jump_timer = st.jump_timer - dt

				if st.jump_timer <= 0 then
					local tgt = Vector3Aux.unbox(st.jump_target)
					local fits = Unit.mover_fits_at(unit, 1, tgt)
					local guard = 0

					while not fits and guard < 40 do
						tgt = tgt + Vector3(0, 0, 0.1)
						guard = guard + 1
						fits = Unit.mover_fits_at(unit, 1, tgt)
					end

					st.jump_target = Vector3Aux.box(st.jump_target, tgt)
					EntityAux.queue_command_master(unit, "mover", "position", Vector3Aux.box({ x = 0, y = 0, z = 0 }, tgt))
					EntityAux.queue_command(unit, "mover", "move_speed", 0)
					st.land_time = LAND_TIME
					st.jump_state = ST_LAND

					return
				else
					local air_time = st._hb_jump_air_time or AIR_TIME
					local sp = Vector3Aux.unbox(st.jump_start_position)
					local cur = sp + (Vector3Aux.unbox(st.jump_target) - sp) * (air_time - st.jump_timer) / air_time

					EntityAux.queue_command_master(unit, "mover", "position", Vector3Aux.box({ x = 0, y = 0, z = 0 }, cur))
				end
			elseif st.jump_state == ST_LAND then
				if changed then
					st.collision_enabled = true
					EntityAux.queue_command_master(unit, "health", "dodge", false)
					EntityAux.queue_command_master(unit, "mover", "ignore_slow", false)
					EntityAux.queue_command_master(unit, "mover", "mover_collisions", true)
					EntityAux.queue_command_master(unit, "mover", "velocity", { x = 0, y = 0, z = 0 })
				end

				EntityAux.queue_command_master(unit, "mover", "position", st.jump_target)
				st.land_time = st.land_time - dt
				EntityAux.queue_command(unit, "mover", "move_speed", 0)

				if st.land_time < 0 then
					st.jump_state = nil
					CharacterStateMachine.animation_event(unit, "no_animation_fullbody")
					CharacterStateMachine.change_state(unit, ctx, CharacterStateIdle)
				end
			end
		end

		function csj.on_exit(unit, ctx, ...)
			local st = ctx.state

			st.waiting_for_jump_raycast = nil
			st.jump_raycast_wait_t = nil
			st.jump_origin_z = nil
			st._hb_jump_max_dist = nil
			st._hb_jump_air_time = nil

			if type(orig_exit) == "function" then
				return orig_exit(unit, ctx, ...)
			end
		end

		csj._hb_jump_fix = true
	end

	install()
	G.install = install
end
