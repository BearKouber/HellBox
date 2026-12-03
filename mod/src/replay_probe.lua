-- [replay probe] 原引擎 3D 木偶回放实机探针 V4（2026-11-27，replay 分支验证用）。
-- V4 修复潜兵与机甲动作：
--   1. 潜兵：按 TutorialNpcComponent / CharacterComponent 源码，先解锁动画层 ("no_animation_fullbody"/"no_animation")，
--      再触发真实持枪 ("wep_assault_rifle" + "aim") 与腿部步态 ("walk" / "jog" / "run")，
--      并按真实米/秒写 move_speed (1.5 / 4.0 / 7.0) 与角度制 walk_direction (deg)；
--   2. 潜兵演示循环：4 秒“面朝虫子举枪横移扫射 (aim + walk + 真实朝向敌人)” ↔ 3 秒“向前冲刺跑 (idle_upper + run)”交替展示；
--   3. 机甲 EXO-44：按 ExosuitStateActivate / VehicleComponent 源码，先发 "activate" 起身，1.5 秒后切 "jog" + move_speed=3.5 迈腿行走；
--   4. 保留原生曳光弹+跳弹、爆炸粒子、3D 音效、CameraManager 自由镜头测试与安全资源包扫描。
do
	local G = ReplayProbeMod or {}
	ReplayProbeMod = G
	G.puppets = G.puppets or {}
	G.poll_t = G.poll_t or 0
	G.demo_on = G.demo_on or false
	G.demo_t = G.demo_t or 0
	G.tracer_t = G.tracer_t or 0
	G.exp_t = G.exp_t or 0
	G.cam_t = G.cam_t or 0
	G.cam_saved = G.cam_saved or nil

	local function dir()
		local appdata = os.getenv and os.getenv("APPDATA")
		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function write_result(lines)
		local d = dir()
		if not d then return end
		local tmp = d .. "replay-probe-result.tmp"
		local f = io.open(tmp, "wb")
		if not f then return end
		f:write(table.concat(lines, "\n"), "\n")
		f:close()
		os.remove(d .. "replay-probe-result.txt")
		os.rename(tmp, d .. "replay-probe-result.txt")
	end

	local function read_cmd()
		local d = dir()
		if not d then return nil end
		local path = d .. "replay-probe-cmd.txt"
		local f = io.open(path, "rb")
		if not f then return nil end
		local text = f:read(256) or ""
		f:close()
		os.remove(path)
		return text:match("^%s*(%S+)")
	end

	local function game_ctx()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if not sm or sm:get_current_state_name() ~= "game" then return nil end
		local st = sm:get_current_state()
		if type(st) ~= "table" or not st.world_proxy then return nil end
		local ok, world = pcall(function() return st.world_proxy:get_world() end)
		if not ok or not world then return nil end
		return st, world
	end

	local function get_cam()
		return rawget(_G, "CameraManager")
	end

	local function find_anchor(st)
		local em = st.entity_manager
		if em and em.all_slaves_iterator then
			for u in em:all_slaves_iterator("character") do
				if Unit.alive(u) then
					local p = Unit.world_position(u, 0)
					local fwd = Quaternion.forward(Unit.world_rotation(u, 0))
					return Vector3(p.x, p.y, p.z), Vector3(fwd.x, fwd.y, 0)
				end
			end
		end
		local cam = get_cam()
		if cam and cam.ground_position then
			local g = cam.ground_position
			return Vector3(g.x or 0, g.y or 0, g.z or 0), Vector3(0, 1, 0)
		end
		return Vector3(0, 0, 0), Vector3(0, 1, 0)
	end

	local function safe_destroy(world, u)
		if u and Unit.alive(u) then
			pcall(World.destroy_unit, world, u)
		end
	end

	local function restore_camera()
		local cam = get_cam()
		if cam and G.cam_saved then
			pcall(function()
				cam:set_state(G.cam_saved.state or "follow")
				if G.cam_saved.follow_distance then
					cam.follow_distance = G.cam_saved.follow_distance
				end
			end)
			G.cam_saved = nil
			G.cam_t = 0
		end
	end

	local function cleanup(world)
		restore_camera()
		if world then
			for _, p in ipairs(G.puppets) do
				for _, sub in ipairs(p.subs or {}) do
					safe_destroy(world, sub)
				end
				safe_destroy(world, p.unit)
			end
		end
		G.puppets = {}
		G.demo_on = false
		G.demo_t = 0
	end

	local function disable_actors(u)
		local ok, n = pcall(Unit.num_actors, u)
		if not ok or type(n) ~= "number" then return end
		for i = 0, n - 1 do
			pcall(function()
				local a = Unit.actor(u, i)
				if a and Actor and Actor.set_collision_enabled then
					Actor.set_collision_enabled(a, false)
				end
				if a and Actor and Actor.set_scene_query_enabled then
					Actor.set_scene_query_enabled(a, false)
				end
			end)
		end
	end

	local function try_anim(u, ev_name)
		local has_ok, has = pcall(Unit.has_animation_event, u, ev_name)
		if has_ok and not has then return false end
		local ok = pcall(Unit.animation_event, u, ev_name)
		return ok
	end

	local function find_var(u, name)
		local ok, idx = pcall(Unit.animation_find_variable, u, name)
		if ok and idx then return idx end
		return nil
	end

	local function set_var(u, idx, val)
		if idx then
			pcall(Unit.animation_set_variable, u, idx, val)
		end
	end

	local function angle_z_deg(v1, v2)
		local ok, rad = pcall(Vector3.angle_z, v1, v2)
		if ok and type(rad) == "number" then
			return math.deg(rad)
		end
		return 0
	end

	local function spawn_helldiver_puppet(world, pos, rot, log)
		local base_path = "characters/helldiver_private_01/helldiver_private_01"
		local ok, u = pcall(World.spawn_unit, world, base_path, pos, rot)
		if not ok or not u then
			log[#log + 1] = "helldiver.spawn=FAIL:" .. tostring(u)
			return nil
		end
		disable_actors(u)
		pcall(Unit.set_unit_visibility, u, false)
		local subs = {}
		local parts = {
			{ "body", "characters/helldiver_private_01/helldiver_default_male_01" },
			{ "helmet", "characters/helldiver_private_01/helldiver_default_helmet_01" },
			{ "cape", "characters/helldiver_private_01/helldiver_default_cape_01" },
		}
		for _, item in ipairs(parts) do
			local okp, pu = pcall(World.spawn_unit, world, item[2], pos, rot)
			if okp and pu then
				local oks, err = pcall(UnitAux.skin_item, u, pu, world, false)
				subs[#subs + 1] = pu
				log[#log + 1] = string.format("helldiver.%s=%s", item[1], oks and "OK" or ("SKIN_ERR:" .. tostring(err)))
			else
				log[#log + 1] = string.format("helldiver.%s=FAIL:%s", item[1], tostring(pu))
			end
		end

		local wp = "equipment/wep_assaultrifle_01"
		local wp_unit = nil
		local okw, wu = pcall(World.spawn_unit, world, wp, pos, rot)
		if okw and wu then
			disable_actors(wu)
			wp_unit = wu
			local ok_link, link_msg = pcall(function()
				local lsm = rawget(_G, "LuaSettingsManager")
				local eq = lsm and lsm:get_settings_by_unit(wu)
				local info = eq and eq.equipment_info
				local node_name = (info and info.wield_node) or "r_hand_attach"
				local ni = Unit.node(u, node_name)
				World.link_unit(world, wu, 0, u, ni)
				if info and info.wield_offset then
					Unit.set_local_position(wu, 0, Vector3(info.wield_offset[1], info.wield_offset[2], info.wield_offset[3]))
				end
				if info and info.wield_rotation then
					Unit.set_local_rotation(wu, 0, Quaternion.from_yaw_pitch_roll(
						math.rad(info.wield_rotation[1]), math.rad(info.wield_rotation[2]), math.rad(info.wield_rotation[3])
					))
				end
				return wp .. "@" .. tostring(node_name)
			end)
			subs[#subs + 1] = wu
			log[#log + 1] = "helldiver.weapon=" .. (ok_link and ("OK:" .. tostring(link_msg)) or ("LINK_ERR:" .. tostring(link_msg)))
		end

		-- 按 TutorialNpcComponent：先解锁默认全屏/开场层，再等 0.1s 切入持枪 + 步态
		local u1 = try_anim(u, "no_animation_fullbody")
		local u2 = try_anim(u, "no_animation")
		local u3 = try_anim(u, "wep_assault_rifle")
		local spd_idx = find_var(u, "move_speed")
		local dir_idx = find_var(u, "walk_direction")
		local lean_idx = find_var(u, "move_lean")
		log[#log + 1] = string.format("helldiver.init_anim=nofull:%s noanim:%s wep:%s vars(spd:%s dir:%s lean:%s)",
			tostring(u1), tostring(u2), tostring(u3), tostring(spd_idx ~= nil), tostring(dir_idx ~= nil), tostring(lean_idx ~= nil))

		return {
			kind = "helldiver", unit = u, wp_unit = wp_unit, subs = subs, phase = 0,
			spd_idx = spd_idx, dir_idx = dir_idx, lean_idx = lean_idx,
			cur_mode = nil, inited = false,
		}
	end

	local function enemy_candidates(st)
		local race = st.generated_level and st.generated_level.enemy
		if race == "bugs" then
			return { "characters/bug_tank/bug_tank", "characters/bug_warrior/bug_warrior" }
		elseif race == "cyborgs" then
			return { "characters/cyborg_hulk/cyborg_hulk", "characters/cyborg_soldier/cyborg_soldier" }
		elseif race == "illuminates" then
			return { "characters/illuminate_tripod/illuminate_tripod", "characters/illuminate_apprentice/illuminate_apprentice" }
		end
		return { "characters/bug_tank/bug_tank" }
	end

	local function spawn_demo(st, world)
		cleanup(world)
		local log = {
			"REPLAY_PROBE_RESULT",
			"cmd=demo_v4",
			"time=" .. os.date("%Y-%m-%d %H:%M:%S"),
			"race=" .. tostring(st.generated_level and st.generated_level.enemy or "unknown"),
			"seed=" .. tostring(st.generated_level and st.generated_level.seed or "unknown"),
		}
		local anchor, fwd = find_anchor(st)
		if Vector3.length(fwd) < 0.01 then fwd = Vector3(0, 1, 0) else fwd = Vector3.normalize(fwd) end
		G.anchor = Vector3Aux.box({}, anchor + fwd * 6.5)
		local center = Vector3Aux.unbox(G.anchor)

		-- 1. 潜兵木偶（4s 举枪瞄虫横移扫射 ↔ 3s 冲刺奔跑）
		local hd = spawn_helldiver_puppet(world, center + Vector3(-3.0, 0, 0), Quaternion.identity(), log)
		if hd then G.puppets[#G.puppets + 1] = hd end

		-- 2. 同阵营怪物木偶
		for _, ep in ipairs(enemy_candidates(st)) do
			local oke, eu = pcall(World.spawn_unit, world, ep, center + Vector3(3.0, 0, 0), Quaternion.identity())
			if oke and eu then
				disable_actors(eu)
				local a_m = try_anim(eu, "walk") or try_anim(eu, "jog") or try_anim(eu, "run") or try_anim(eu, "move")
				local espd = find_var(eu, "move_speed")
				local edir = find_var(eu, "walk_direction")
				G.puppets[#G.puppets + 1] = {
					kind = "enemy", path = ep, unit = eu, subs = {}, phase = math.pi,
					spd_idx = espd, dir_idx = edir,
				}
				log[#log + 1] = string.format("enemy.spawn=OK:%s (anim:%s spd:%s)", ep, tostring(a_m), tostring(espd ~= nil))
				break
			end
		end

		-- 3. 机甲木偶（先 activate 起身，1.5s 后切 jog + move_speed=3.5 迈腿）
		local vp = "gameobjects/gameobject_mechsuit_01"
		local okv, vu = pcall(World.spawn_unit, world, vp, center + Vector3(0, 4.5, 0), Quaternion.identity())
		if okv and vu then
			disable_actors(vu)
			local a_act = try_anim(vu, "activate")
			local vspd = find_var(vu, "move_speed")
			local vdir = find_var(vu, "walk_direction")
			G.puppets[#G.puppets + 1] = {
				kind = "vehicle", path = vp, unit = vu, subs = {}, phase = math.pi * 0.5,
				spd_idx = vspd, dir_idx = vdir, activated = false,
			}
			log[#log + 1] = string.format("vehicle.spawn=OK:%s (activate:%s spd:%s dir:%s)",
				vp, tostring(a_act), tostring(vspd ~= nil), tostring(vdir ~= nil))
		else
			log[#log + 1] = "vehicle.spawn=FAIL:" .. tostring(vu)
		end

		local ok_snd, err_snd = pcall(function()
			TimpaniWorld.trigger_event(World.timpani_world(world), "vo_taunt", center)
		end)
		log[#log + 1] = "sound_3d.test=" .. (ok_snd and "OK:vo_taunt" or ("FAIL:" .. tostring(err_snd)))

		G.demo_on = true
		G.demo_t = 0
		G.tracer_t = 0
		G.exp_t = 0
		write_result(log)
	end

	local function run_scan(st)
		local cam = get_cam()
		local pm = rawget(_G, "Boot") and Boot.package_manager
		local race = st.generated_level and st.generated_level.enemy or "unknown"
		local log = {
			"REPLAY_PROBE_RESULT",
			"cmd=scan_v4",
			"time=" .. os.date("%Y-%m-%d %H:%M:%S"),
			"race=" .. tostring(race),
			"seed=" .. tostring(st.generated_level and st.generated_level.seed or "unknown"),
			"has_effect_manager=" .. tostring(st.effect_manager ~= nil),
			"has_global_CameraManager=" .. tostring(cam ~= nil),
			"camera_state=" .. tostring(cam and cam.state or "nil"),
			"has_Boot_package_manager=" .. tostring(pm ~= nil),
		}
		if pm and pm.is_package_online then
			for _, pkg in ipairs({
				"resource_packages/mission_common",
				"resource_packages/race_bugs",
				"resource_packages/race_cyborgs",
				"resource_packages/race_illuminates",
			}) do
				local ok, on = pcall(pm.is_package_online, pm, pkg)
				log[#log + 1] = string.format("pkg_online[%s]=%s", pkg, tostring(ok and on))
			end
		end
		write_result(log)
	end

	local function start_cam_test()
		local cam = get_cam()
		if not cam then
			write_result({ "REPLAY_PROBE_RESULT", "cmd=cam", "result=NO_GLOBAL_CAMERA_MANAGER" })
			return
		end
		if not G.cam_saved then
			G.cam_saved = { state = cam.state, follow_distance = cam.follow_distance }
		end
		local base = cam.position and Vector3Aux.unbox(cam.position) or Vector3(0, 0, 15)
		G.cam_origin = Vector3Aux.box({}, base)
		G.cam_t = 3.5
		local ok, err = pcall(cam.set_state, cam, "static")
		write_result({
			"REPLAY_PROBE_RESULT",
			"cmd=cam_v4",
			"time=" .. os.date("%Y-%m-%d %H:%M:%S"),
			"prev_state=" .. tostring(G.cam_saved.state),
			"set_static=" .. (ok and "OK" or ("FAIL:" .. tostring(err))),
			"duration_s=3.5",
		})
	end

	local function step_demo(st, world, dt)
		if not G.demo_on or not G.anchor then return end
		G.demo_t = G.demo_t + dt
		G.tracer_t = G.tracer_t + dt
		G.exp_t = G.exp_t + dt

		local center = Vector3Aux.unbox(G.anchor)
		local en_p = nil
		for _, p in ipairs(G.puppets) do
			if p.kind == "enemy" and Unit.alive(p.unit) then en_p = p end
		end

		-- 先更新虫子位置，方便潜兵精确瞄准它
		local en_pos = center + Vector3(3.0, 0, 0)
		if en_p then
			local ang = G.demo_t * 0.85 + en_p.phase
			en_pos = Vector3(center.x + math.cos(ang) * 3.0, center.y + math.sin(ang) * 3.0, center.z)
			local dir_e = Vector3(-math.sin(ang), math.cos(ang), 0)
			pcall(Unit.set_local_position, en_p.unit, 0, en_pos)
			pcall(Unit.set_local_rotation, en_p.unit, 0, Quaternion.look(dir_e, Vector3.up()))
			set_var(en_p.unit, en_p.spd_idx, 2.6)
			set_var(en_p.unit, en_p.dir_idx, 0.0)
		end

		-- 周期 7 秒：前 4 秒「面朝虫子举枪横移扫射 (aim + walk)」，后 3 秒「收枪向前冲刺 (idle_upper + run)」
		local cycle = G.demo_t % 7.0
		local is_aiming = cycle < 4.0
		local hd_pos, hd_face

		for _, p in ipairs(G.puppets) do
			if p.kind == "helldiver" and Unit.alive(p.unit) then
				-- 按当前模式选真实移速（举枪 1.6 m/s，奔跑 5.5 m/s）
				local speed = is_aiming and 1.6 or 5.5
				local rad = 3.0
				p.ang = (p.ang or 0) + (speed / rad) * dt
				local pos = Vector3(center.x + math.cos(p.ang) * rad, center.y + math.sin(p.ang) * rad, center.z)
				local move_dir = Vector3(-math.sin(p.ang), math.cos(p.ang), 0)
				local face_dir = move_dir
				if is_aiming then
					local to_e = en_pos - pos
					to_e.z = 0
					if Vector3.length(to_e) > 0.05 then face_dir = Vector3.normalize(to_e) end
				end
				pcall(Unit.set_local_position, p.unit, 0, pos)
				pcall(Unit.set_local_rotation, p.unit, 0, Quaternion.look(face_dir, Vector3.up()))

				-- 延迟 0.15s 后触发状态机切换，避免第 0 帧事件被初始状态吞掉
				if G.demo_t >= 0.15 then
					local want = is_aiming and "aim_walk" or "run_free"
					if p.cur_mode ~= want then
						p.cur_mode = want
						try_anim(p.unit, "wep_assault_rifle")
						if is_aiming then
							try_anim(p.unit, "aim")
							try_anim(p.unit, "walk")
						else
							try_anim(p.unit, "idle_upper")
							try_anim(p.unit, "run")
						end
					end
					-- 关键：move_speed 单位是米/秒（walk=1.5, jog=4.0, run=7.0），walk_direction 单位是度！
					set_var(p.unit, p.spd_idx, is_aiming and 1.5 or 6.0)
					set_var(p.unit, p.dir_idx, angle_z_deg(face_dir, move_dir))
					set_var(p.unit, p.lean_idx, 0.0)
				end
				hd_pos = pos
				hd_face = face_dir
			elseif p.kind == "vehicle" and Unit.alive(p.unit) then
				-- 前 1.5 秒原地起身 (activate)，之后绕外圈迈腿行走 (jog + move_speed=3.5)
				if G.demo_t < 1.5 then
					set_var(p.unit, p.spd_idx, 0.0)
				else
					if not p.activated then
						p.activated = true
						try_anim(p.unit, "jog")
					end
					local speed = 3.2
					local rad = 4.8
					p.ang = (p.ang or p.phase) + (speed / rad) * dt
					local pos = Vector3(center.x + math.cos(p.ang) * rad, center.y + math.sin(p.ang) * rad, center.z)
					local move_dir = Vector3(-math.sin(p.ang), math.cos(p.ang), 0)
					pcall(Unit.set_local_position, p.unit, 0, pos)
					pcall(Unit.set_local_rotation, p.unit, 0, Quaternion.look(move_dir, Vector3.up()))
					set_var(p.unit, p.spd_idx, speed)
					set_var(p.unit, p.dir_idx, 0.0)
				end
			end
		end

		-- 仅在举枪瞄准阶段每 0.25s 从潜兵朝向虫子发射原生曳光弹 + 跳弹火星！
		if is_aiming and G.tracer_t >= 0.25 and hd_pos and st.effect_manager and st.effect_manager.spawn_tracer then
			G.tracer_t = 0
			local from = hd_pos + (hd_face or Vector3(0, 1, 0)) * 0.7 + Vector3(0, 0, 1.15)
			local to = en_pos + Vector3(0, 0, 0.9)
			local nrm = Vector3.normalize(from - to)
			pcall(st.effect_manager.spawn_tracer, st.effect_manager, "rifle_tracer", from, to, true, nrm, true)
		end

		if G.exp_t >= 3.5 then
			G.exp_t = 0
			pcall(World.create_particles, world, "effects/wep_impactgrenade_explosion", center + Vector3(0, 0, 0.2))
		end
	end

	local function step_cam(dt)
		if G.cam_t <= 0 or not G.cam_origin then return end
		G.cam_t = G.cam_t - dt
		local cam = get_cam()
		if not cam then G.cam_t = 0; return end
		if G.cam_t <= 0 then
			restore_camera()
			write_result({
				"REPLAY_PROBE_RESULT",
				"cmd=cam_v4",
				"time=" .. os.date("%Y-%m-%d %H:%M:%S"),
				"status=RESTORED_TO_FOLLOW",
			})
			return
		end
		local prog = (3.5 - G.cam_t) / 3.5
		local offset = math.sin(prog * math.pi) * 6.5
		local base = Vector3Aux.unbox(G.cam_origin)
		pcall(cam.set_position, cam, Vector3(base.x + offset, base.y + offset * 0.5, base.z + 2.5))
	end

	local function tick(dt)
		local st, world = game_ctx()
		if not st then
			if #G.puppets > 0 or G.demo_on then
				G.puppets = {}
				G.demo_on = false
				G.cam_saved = nil
				G.cam_t = 0
			end
			return
		end

		G.poll_t = G.poll_t + dt
		if G.poll_t >= 0.25 then
			G.poll_t = 0
			local cmd = read_cmd()
			if cmd == "demo" then
				spawn_demo(st, world)
			elseif cmd == "scan" then
				run_scan(st)
			elseif cmd == "cam" then
				start_cam_test()
			elseif cmd == "stop" then
				cleanup(world)
				write_result({ "REPLAY_PROBE_RESULT", "cmd=stop", "time=" .. os.date("%Y-%m-%d %H:%M:%S"), "status=CLEANED" })
			end
		end

		step_demo(st, world, dt)
		step_cam(dt)
	end

	local wm = rawget(_G, "WorldManager")
	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.wrapped then
		local orig = wm.update
		G.wrapped = function(self, dt, ...)
			pcall(tick, type(dt) == "number" and dt or 0.016)
			return orig(self, dt, ...)
		end
		wm.update = G.wrapped
	end
end
