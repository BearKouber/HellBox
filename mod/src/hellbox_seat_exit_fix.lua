-- [hellbox seat exit fix] 载具下车防穿地修复（2026-11-30）。
-- 由 build.py 追加到 character_state_machine 末尾，位于 hellbox_jump_fix.lua 之后。
--
-- 原版漏洞（lua/components/seat_component.lua）：
--   载具下车时先取 enter_node 的世界坐标 exit_pos，仅校验 Unit.mover_fits_at 与从车身中心指向 exit_pos 的水平防穿墙射线，
--   没有向下检测脚下地表。当载具停在斜坡、洼地或台阶边缘（如导弹发射台）发生微倾时，enter_node 可能落在地表单面碰撞网格
--   下方（例如 z = -0.284），mover_fits_at 在地底空腔内返回 true，角色下车后直接掉穿地图坠入地底虚空。
--
-- 修复原则（尊重原版悬崖地形杀）：
--   仅当 exit_pos 正下方存在合法地表（或被 0.25m 半径四面实心地面完全包围的极窄地形拼接细缝）且 exit_pos.z 低于地表时，
--   将下车点 Z 原地抬升到 hit_pos.z + 0.05（不改动 X/Y，不改发 blocked）；
--   若车门探出悬崖外、下方本来无地面，则完全不干预，照原版掉出悬崖。
--
-- 双层挂钩：
--   1. SeatComponent.trigger_rpc_event_to（截获 "rpc_on_exit_seat"）：载具拥有者（通常是房主）修正后发给全队，无 HellBox 队友同样受益。
--   2. CharacterComponent.rpc_on_exit_seat：本机作为客机连原版房主时，接收端再做一次本地地表校正。
-- 开关：HellBoxOptions.seat_exit_fix（功能页 → Bug 修复，options.txt 热生效）。
do
	local G = HellBoxSeatExitFix or {}

	HellBoxSeatExitFix = G

	local LIFT_MARGIN = 0.05
	local RAY_UP = 2.0
	local RAY_LEN = 4.5
	local MIN_GROUND_Z = -1.0
	local MAX_GROUND_UP = 1.5
	local MIN_NORMAL_Z = 0.5
	local SEAM_OFFSET = 0.25
	local SEAM_DIRS = {
		{ SEAM_OFFSET, 0 },
		{ -SEAM_OFFSET, 0 },
		{ 0, SEAM_OFFSET },
		{ 0, -SEAM_OFFSET },
	}

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "seat_exit_fix", tostring(msg))
		end
	end

	local function enabled()
		local opts = rawget(_G, "HellBoxOptions")

		return type(opts) == "table" and opts.seat_exit_fix == true
	end

	local function get_physics_world(comp)
		local wp = type(comp) == "table" and comp.world_proxy

		if wp then
			if type(wp.get_physics_world) == "function" then
				local ok, pw = pcall(wp.get_physics_world, wp)

				if ok and pw then
					return pw
				end
			end

			if type(wp.get_world) == "function" then
				local ok, w = pcall(wp.get_world, wp)

				if ok and w then
					local ok2, pw = pcall(World.physics_world, w)

					if ok2 and pw then
						return pw
					end
				end
			end
		end

		local wm = rawget(_G, "WorldManager")

		if type(wm) == "table" and type(wm.get_world_proxy) == "function" then
			local ok, gwp = pcall(wm.get_world_proxy, wm, "game_world")

			if ok and gwp and type(gwp.get_world) == "function" then
				local ok2, w = pcall(gwp.get_world, gwp)

				if ok2 and w then
					local ok3, pw = pcall(World.physics_world, w)

					if ok3 and pw then
						return pw
					end
				end
			end
		end

		return nil
	end

	local function ray_ground_z(pw, x, y, from_z, max_z, seat_unit)
		local ok, hit, hit_pos, _dist, normal, actor = pcall(
			PhysicsWorld.immediate_raycast,
			pw,
			Vector3(x, y, from_z),
			Vector3.down(),
			RAY_LEN,
			"closest",
			"collision_filter",
			"spawn_check"
		)

		if not (ok and hit and hit_pos and actor) then
			return nil
		end

		local ok_u, u = pcall(Actor.unit, actor)

		if not (ok_u and u and u ~= seat_unit and Unit.alive(u)) then
			return nil
		end

		local ok_d, has_surf = pcall(Unit.has_data, u, "surface_properties")

		if not (ok_d and has_surf) then
			return nil
		end

		if normal and normal.z < MIN_NORMAL_Z then
			return nil
		end

		local gz = hit_pos.z

		if gz <= MIN_GROUND_Z or gz >= max_z then
			return nil
		end

		return gz
	end

	local function fix_exit_position(comp, seat_unit, char_unit, exit_pos)
		if not (enabled() and exit_pos and seat_unit and Unit.alive(seat_unit)) then
			return exit_pos
		end

		local pw = get_physics_world(comp)

		if not pw then
			return exit_pos
		end

		local ok_vp, vpos = pcall(Unit.world_position, seat_unit, 0)
		local veh_z = (ok_vp and vpos and vpos.z) or exit_pos.z
		local base_z = math.max(veh_z, exit_pos.z)
		local from_z = base_z + RAY_UP
		local max_z = base_z + MAX_GROUND_UP
		local ex, ey, ez = exit_pos.x, exit_pos.y, exit_pos.z

		-- 1) 正上方单点向下探测地面
		local gz = ray_ground_z(pw, ex, ey, from_z, max_z, seat_unit)

		-- 2) 若单点恰好落入模型拼接极窄细缝，仅当 0.25m 半径四面均为实心地面时才视为地表细缝；
		--    只要有任何一侧无地面（如悬崖边/悬崖外），保持原样放行，让玩家按原版掉下去。
		if not gz then
			local max_seam_z = nil

			for i = 1, #SEAM_DIRS do
				local d = SEAM_DIRS[i]
				local sz = ray_ground_z(pw, ex + d[1], ey + d[2], from_z, max_z, seat_unit)

				if not sz then
					max_seam_z = nil

					break
				end

				if not max_seam_z or sz > max_seam_z then
					max_seam_z = sz
				end
			end

			gz = max_seam_z
		end

		if not gz or ez >= gz + LIFT_MARGIN then
			return exit_pos
		end

		local target_z = gz + LIFT_MARGIN
		local cand = Vector3(ex, ey, target_z)

		-- 若角色有效，确认抬升后不会卡进上方矮障碍；尽量挑一个 mover_fits_at 通过的最小抬升高度
		if char_unit and Unit.alive(char_unit) then
			local ok_fit, fits = pcall(Unit.mover_fits_at, char_unit, 0, cand)

			if ok_fit and not fits then
				local found = nil

				for step = 1, 4 do
					local try_p = Vector3(ex, ey, target_z + step * 0.15)
					local ok2, f2 = pcall(Unit.mover_fits_at, char_unit, 0, try_p)

					if ok2 and f2 then
						found = try_p

						break
					end
				end

				if found then
					cand = found
				end
			end
		end

		log(string.format("lifted seat exit pos (%.2f, %.2f): z %.3f -> %.3f (ground=%.3f)", ex, ey, ez, cand.z, gz))

		return cand
	end

	local function install()
		local sc = rawget(_G, "SeatComponent")
		local cc = rawget(_G, "CharacterComponent")
		local done = true

		if type(sc) == "table" and type(sc.trigger_rpc_event_to) == "function" then
			if not rawget(sc, "_hb_seat_exit_fix") then
				local orig_rpc_to = sc.trigger_rpc_event_to

				sc.trigger_rpc_event_to = function(self, peer, rpc_name, seat_unit, char_unit, seat_idx, exit_pos, ...)
					if rpc_name == "rpc_on_exit_seat" and exit_pos ~= nil then
						local ok, fixed = pcall(fix_exit_position, self, seat_unit, char_unit, exit_pos)

						if ok and fixed ~= nil then
							exit_pos = fixed
						end
					end

					return orig_rpc_to(self, peer, rpc_name, seat_unit, char_unit, seat_idx, exit_pos, ...)
				end
				rawset(sc, "_hb_seat_exit_fix", true)
			end
		else
			done = false
		end

		if type(cc) == "table" and type(cc.rpc_on_exit_seat) == "function" then
			if not rawget(cc, "_hb_seat_exit_fix") then
				local orig_on_exit = cc.rpc_on_exit_seat

				cc.rpc_on_exit_seat = function(self, sender, seat_unit, char_unit, seat_idx, exit_pos, ...)
					if exit_pos ~= nil and seat_unit and char_unit and Unit.alive(char_unit)
							and EntityAux.has_component_master(char_unit, self.name) then
						local ok, fixed = pcall(fix_exit_position, self, seat_unit, char_unit, exit_pos)

						if ok and fixed ~= nil then
							exit_pos = fixed
						end
					end

					return orig_on_exit(self, sender, seat_unit, char_unit, seat_idx, exit_pos, ...)
				end
				rawset(cc, "_hb_seat_exit_fix", true)
			end
		else
			done = false
		end

		return done
	end

	local ok_init, init_done = pcall(install)

	if not (ok_init and init_done) then
		local wm = rawget(_G, "WorldManager")

		if type(wm) == "table" and type(wm.update) == "function" and not G.waiting then
			G.waiting = true

			local orig_update = wm.update

			wm.update = function(self, ...)
				if G.waiting then
					local ok, done = pcall(install)

					if ok and done then
						G.waiting = false
					end
				end

				return orig_update(self, ...)
			end
		end
	end
end
