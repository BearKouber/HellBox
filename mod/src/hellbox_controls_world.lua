-- HellBox 控件游戏侧世界与气候 K25 / K26（hellbox_controls_world.lua，2026-12-05 批次 7）
-- 共用全局 HellBoxControls 表：
-- 1) K25 行星天灾与物理重力（E176～E181）：
--    - E176 投掷物物理重力倍率（k25_gravity，PhysicsWorld.set_gravity，硬下限 0.35x，关掉/退局还原 -18）；
--    - E177 游走电磁风暴（k25_emp_diam/spd，确定性轨迹全端同步，点号静态签名的 StratagemsDisabledAreaComponent.is_unit_inside_any_area，进出边沿发打断命令+蓝紫光点）；
--    - E178 周期行星陨石火雨（k25_meteor_sec/cnt，房主预警 1.5s+地面预警光点，距活潜兵 5~22m 环，真实 ExplosionManager:do_explosion，半径独立封顶）；
--    - E179 周期野生静滞场（k25_static_sec/dur，房主贴地 spawn_entity 刷 gameobjects/gameobject_static_field 并传 position/upgrade_value，同场 <=3 团）；
--    - E180 周期随机落雷风暴（k25_lightning_sec，房主预警 1.5s+地面光点，tesla_lightning 粒子 + 真实 do_explosion 附眩晕）；
--    - E181 周期地壳大地震（k25_quake_sec/dur/stun_on，无伤震倒站立未趴地未坐车且不处危险状态潜兵，远端走 rpc_add_status_request("regular_knockdown")，带震屏反馈）；
-- 2) K26 时间、昼夜气候与战场氛围（E182～E186）：
--    - E182 动快停慢 SUPERHOT（time_mode="superhot"，仅单人/本地同屏，联机判 player_go:owned()==false/is_server==false/Network 强制 1.0，读 CharacterComponent 真实速度/输入/动作，退局还原 1.0）；
--    - E183 血月夜魔（k26_bloodmoon_on，昼夜双面敌军移速/真实 damage 总线伤害/巡逻间隔，走总线不累乘）；
--    - E184 赛博霓虹夜战（k26_neon_on/glow/r，can_get 校验，脚下 1P~4P omni 点光源实时更新参数 + 缓存 world 退局全销毁复位）；
--    - E185 尸体与残骸持久留存（k26_corpse_sec/cap，分别按真实签名包 DecayManager.decay/predict_decay，去重计数，软上限用 remove_unit 回收最老，报复关豁免）；
--    - E186 气候光影动态轮盘（k26_weather_cycle，开局 can_get 探测原版 5 个 effects/generated/camera_* 粒子并实际驱动 CameraManager 切换与还原）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

		-- ============================================================ 运行期状态（跨局 reset_world 清空，踩坑 #20）
		C._k25_grav_applied = C._k25_grav_applied or nil
		C._k25_grav_pw = C._k25_grav_pw or nil
		C._k25_emp_inside_local = C._k25_emp_inside_local or false
		C._k25_emp_inside_by_unit = C._k25_emp_inside_by_unit or {}
		C._k25_emp_light = C._k25_emp_light or nil
		C._k25_emp_light_world = C._k25_emp_light_world or nil
		C._k25_meteor_next = C._k25_meteor_next or nil
		C._k25_meteor_queue = C._k25_meteor_queue or {}
		C._k25_static_next = C._k25_static_next or nil
		C._k25_static_units = C._k25_static_units or {}
		C._k25_light_next = C._k25_light_next or nil
		C._k25_light_queue = C._k25_light_queue or {}
		C._k25_quake_next = C._k25_quake_next or nil
		C._k25_quake_end = C._k25_quake_end or 0
		C._k26_superhot_active = C._k26_superhot_active or false
		C._k26_superhot_cur = C._k26_superhot_cur or 1.0
		C._k26_neon_lights = C._k26_neon_lights or {}
		C._k26_neon_world = C._k26_neon_world or nil
		C._k26_neon_params = C._k26_neon_params or {}
		C._k26_corpse_list = C._k26_corpse_list or {}
		C._k26_weather_pool = C._k26_weather_pool or nil
		C._k26_weather_idx = C._k26_weather_idx or 0
		C._k26_weather_next = C._k26_weather_next or nil
		C._k26_weather_active_fx = C._k26_weather_active_fx or nil
		C._k26_weather_applied = C._k26_weather_applied or false

		C.K26_NEON_COLORS = {
			{ 0.15, 0.95, 1.00 }, -- 1P 青色
			{ 1.00, 0.25, 0.85 }, -- 2P 品红
			{ 0.25, 1.00, 0.35 }, -- 3P 荧光绿
			{ 1.00, 0.85, 0.15 }, -- 4P 亮黄
		}
		-- 原版真实镜头天气粒子路径（与 custom_modifiers.lua:121-126 一致）
		C.K26_WEATHER_CANDIDATES = {
			"effects/generated/camera_snow_blowing_snow",
			"effects/generated/camera_snow_light_snow",
			"effects/generated/camera_forest_light_rain",
			"effects/generated/camera_city_embers",
			"effects/generated/camera_desert_wind",
		}

		C._world_color = function(a, r, g, b)
			local cf = rawget(_G, "Color")
			if type(cf) == "function" then
				local ok, col = pcall(cf, a, r, g, b)
				if ok and col ~= nil then return col end
			end
			return { a, r, g, b }
		end

		C._world_vec3 = function(x, y, z)
			local V3 = rawget(_G, "Vector3")
			local callable = (type(V3) == "function")
				or (type(V3) == "table" and getmetatable(V3) ~= nil and type(getmetatable(V3).__call) == "function")
			if callable then
				local ok, v = pcall(V3, x or 0, y or 0, z or 0)
				if ok and v ~= nil then return v end
			end
			return { x or 0, y or 0, z or 0, x = x or 0, y = y or 0, z = z or 0 }
		end

		C._world_unit_pos = function(u)
			if not u or not C.unit_alive(u) then return nil end
			if type(C._read_unit_pos_tbl) == "function" then
				local p = C._read_unit_pos_tbl(u)
				if type(p) == "table" then
					local x = tonumber(p.x) or tonumber(p[1])
					local y = tonumber(p.y) or tonumber(p[2])
					local z = tonumber(p.z) or tonumber(p[3]) or 0
					if x ~= nil and y ~= nil then
						return { x, y, z, x = x, y = y, z = z }
					end
				end
			end
			local U = rawget(_G, "Unit")
			if type(U) == "table" and type(U.world_position) == "function" then
				local ok, v = pcall(U.world_position, u, 0)
				if ok and v ~= nil then
					local V3 = rawget(_G, "Vector3")
					if type(V3) == "table" and type(V3.to_elements) == "function" then
						local ok2, x, y, z = pcall(V3.to_elements, v)
						if ok2 and type(x) == "number" then
							return { x, y, z or 0, x = x, y = y, z = z or 0 }
						end
					end
					if type(v) == "table" then
						local x = tonumber(v.x) or tonumber(v[1])
						local y = tonumber(v.y) or tonumber(v[2])
						local z = tonumber(v.z) or tonumber(v[3]) or 0
						if x ~= nil and y ~= nil then
							return { x, y, z, x = x, y = y, z = z }
						end
					end
				end
			end
			return nil
		end

		C._world_dist2d = function(p1, p2)
			if type(p1) ~= "table" or type(p2) ~= "table" then return math.huge end
			local x1 = tonumber(p1.x) or tonumber(p1[1]) or 0
			local y1 = tonumber(p1.y) or tonumber(p1[2]) or 0
			local x2 = tonumber(p2.x) or tonumber(p2[1]) or 0
			local y2 = tonumber(p2.y) or tonumber(p2[2]) or 0
			local dx = x1 - x2
			local dy = y1 - y2
			return math.sqrt(dx * dx + dy * dy)
		end

		C._world_get_pw = function(state)
			local W = rawget(_G, "World")
			local world = type(state) == "table" and state.world or nil
			if world and type(W) == "table" and type(W.physics_world) == "function" then
				local ok, pw = pcall(W.physics_world, world)
				if ok and pw ~= nil then return pw end
			end
			if type(state) == "table" and state.physics_world ~= nil then
				return state.physics_world
			end
			return nil
		end

		C._world_ground_pos = function(state, pos)
			local x = (type(pos) == "table" and (tonumber(pos.x) or tonumber(pos[1]))) or 0
			local y = (type(pos) == "table" and (tonumber(pos.y) or tonumber(pos[2]))) or 0
			local z = (type(pos) == "table" and (tonumber(pos.z) or tonumber(pos[3]))) or 0
			local pw = C._world_get_pw(state)
			local PW = rawget(_G, "PhysicsWorld")
			if pw ~= nil and type(PW) == "table" and type(PW.immediate_raycast) == "function" then
				local ok, hit, hpos = pcall(PW.immediate_raycast, pw, C._world_vec3(x, y, z + 30.0), C._world_vec3(0, 0, -1), 100.0, "closest", "types", "statics")
				if ok and hit and hpos ~= nil then
					local V3 = rawget(_G, "Vector3")
					if type(V3) == "table" and type(V3.to_elements) == "function" then
						local ok2, hx, hy, hz = pcall(V3.to_elements, hpos)
						if ok2 and type(hz) == "number" then
							return { hx or x, hy or y, hz, x = hx or x, y = hy or y, z = hz }
						end
					elseif type(hpos) == "table" then
						local hz = tonumber(hpos.z) or tonumber(hpos[3]) or z
						return { x, y, hz, x = x, y = y, z = hz }
					end
				end
			end
			return { x, y, z, x = x, y = y, z = z }
		end

		C._world_safe_ring_pos = function(state, r_min, r_max)
			local avs = C.all_alive_avatars(state)
			local bx, by, bz = 0, 0, 0
			if #avs > 0 then
				local p = C._world_unit_pos(avs[math.random(1, #avs)])
				if type(p) == "table" then
					bx = tonumber(p.x) or tonumber(p[1]) or 0
					by = tonumber(p.y) or tonumber(p[2]) or 0
					bz = tonumber(p.z) or tonumber(p[3]) or 0
				end
			end
			local ang = math.random() * 6.283185
			local dist = r_min + math.random() * math.max(0.5, r_max - r_min)
			local rx = bx + math.cos(ang) * dist
			local ry = by + math.sin(ang) * dist
			return { rx, ry, bz, x = rx, y = ry, z = bz }
		end

		C._world_mission_time = function()
			if type(bus.mission_time) == "function" then
				local ok, t = pcall(bus.mission_time)
				if ok and type(t) == "number" then return t end
			end
			return C.now_sec()
		end

		C._world_can_get = function(kind, path)
			local app = rawget(_G, "Application")
			if type(app) == "table" and type(app.can_get) == "function" then
				local ok, v = pcall(app.can_get, kind, path)
				return ok and v == true
			end
			return true
		end

		C._world_spawn_marker_light = function(state, pos, rgb, rad)
			if type(state) ~= "table" or not state.world then return nil end
			if not C._world_can_get("unit", "units/lights/flare_01") then return nil end
			local W = rawget(_G, "World")
			local U = rawget(_G, "Unit")
			local L = rawget(_G, "Light")
			if type(W) ~= "table" or type(W.spawn_unit) ~= "function" then return nil end
			local x = tonumber(pos.x) or tonumber(pos[1]) or 0
			local y = tonumber(pos.y) or tonumber(pos[2]) or 0
			local z = (tonumber(pos.z) or tonumber(pos[3]) or 0) + 0.5
			local ok_s, lu = pcall(W.spawn_unit, state.world, "units/lights/flare_01", C._world_vec3(x, y, z))
			if not (ok_s and lu ~= nil) then return nil end
			if type(U) == "table" and type(U.light) == "function" and type(L) == "table" then
				local ok_l, lt = pcall(U.light, lu, 0)
				if ok_l and lt then
					if type(L.set_type) == "function" then pcall(L.set_type, lt, "omni") end
					if type(L.set_casts_shadows) == "function" then pcall(L.set_casts_shadows, lt, false) end
					if type(L.set_falloff_end) == "function" then pcall(L.set_falloff_end, lt, rad or 5) end
					if type(L.set_color_filter) == "function" and type(rgb) == "table" then
						pcall(L.set_color_filter, lt, C._world_vec3(rgb[1], rgb[2], rgb[3]))
					end
				end
			end
			return lu
		end

		C._world_destroy_unit_safe = function(world, u)
			if not world or not u then return end
			local W = rawget(_G, "World")
			if type(W) == "table" and type(W.destroy_unit) == "function" and C.unit_alive(u) then
				pcall(W.destroy_unit, world, u)
			end
		end

		C._world_no_shake_active = function()
			local hop = rawget(_G, "HellBoxHop")
			if type(hop) == "table" and type(hop.config) == "table" and tostring(hop.config.no_screen_shake) == "1" then
				return true
			end
			local perf = rawget(_G, "HellBoxPerf")
			if type(perf) == "table" and type(perf.cfg) == "table" and tostring(perf.cfg.no_shake) == "1" then
				return true
			end
			return false
		end

		-- ============================================================ K25 E176：投掷物物理重力倍率
		C.step_k25_gravity = function(state)
			local mult = C.num("k25_gravity", 1.0, 0.35, 1.50)
			local want = (math.abs(mult - 1.0) > 1e-4) and (-18.0 * mult) or -18.0
			if C._k25_grav_applied == want then return end
			local pw = C._world_get_pw(state)
			local PW = rawget(_G, "PhysicsWorld")
			if pw ~= nil and type(PW) == "table" and type(PW.set_gravity) == "function" then
				local ok = pcall(PW.set_gravity, pw, C._world_vec3(0, 0, want))
				if ok then
					C._k25_grav_applied = want
					C._k25_grav_pw = pw
				end
			end
		end

		-- ============================================================ K25 E177：游走电磁风暴
		C.k25_emp_center = function(state)
			local diam = math.floor(C.num("k25_emp_diam", 0, 0, 50) + 0.5)
			if diam <= 0 then return nil, 0 end
			local spd = C.num("k25_emp_spd", 4, 2, 8)
			local seed = (type(state) == "table" and type(state.generated_level) == "table" and tonumber(state.generated_level.seed)) or 1337
			local t = C._world_mission_time()
			-- 确定性李萨如游走轨迹（全端一致，不需新增网络消息）
			local omega1 = spd / 42.0
			local omega2 = spd / 59.0
			local cx = math.sin(t * omega1 + (seed % 97)) * 45.0
			local cy = math.cos(t * omega2 + (seed % 53)) * 45.0
			return { cx, cy, 0, x = cx, y = cy, z = 0 }, diam * 0.5
		end

		-- 原版点号静态调用：StratagemsDisabledAreaComponent.is_unit_inside_any_area(unit, entity_manager)
		C._wrap_k25_emp_area = function(cls)
			if type(cls) ~= "table" or type(cls.is_unit_inside_any_area) ~= "function" then return false end
			if rawget(cls, "_hb_ctl_k25_emp") then return true end
			local orig_in = cls.is_unit_inside_any_area
			cls.is_unit_inside_any_area = function(unit, em, ...)
				local res = orig_in(unit, em, ...)
				if res then return true end
				local state = C.current_game_state()
				local center, rad = C.k25_emp_center(state)
				if center and rad > 0 and unit and C.unit_alive(unit) then
					local up = C._world_unit_pos(unit)
					if up and C._world_dist2d(up, center) <= rad then
						return true
					end
				end
				return false
			end
			cls._hb_ctl_k25_emp = true
			C.log("装上了：StratagemsDisabledAreaComponent.is_unit_inside_any_area (k25_emp)", "INFO")
			return true
		end

		-- ============================================================ K25 E178/E179/E180/E181：房主周期天灾
		C._world_trigger_explosion = function(state, pos, radius, dmg, opts)
			local gpos = C._world_ground_pos(state, pos)
			local px = tonumber(gpos.x) or tonumber(gpos[1]) or 0
			local py = tonumber(gpos.y) or tonumber(gpos[2]) or 0
			local pz = tonumber(gpos.z) or tonumber(gpos[3]) or 0
			local vpos = C._world_vec3(px, py, pz)
			local v3a = rawget(_G, "Vector3Aux")
			local boxed = (type(v3a) == "table" and type(v3a.box) == "function")
				and v3a.box({ x = 0, y = 0, z = 0 }, vpos)
				or { x = px, y = py, z = pz }

			local mgr = (type(state) == "table" and state.explosion_manager) or rawget(_G, "ExplosionManager")
			if type(mgr) == "table" and type(mgr.do_explosion) == "function" then
				local info = {
					blast_radius = radius,
					center_radius = radius * 0.45,
					center_power = dmg,
					blast_power = math.floor(dmg * 0.65),
					armorpiercing = true,
					force = (type(opts) == "table" and opts.force) or 12,
					_hb_cap_radius = true,
				}
				if type(opts) == "table" and opts.stun then
					info.hit_status_effects = { "flashbang_stun" }
				end
				local es = rawget(_G, "EffectSettings")
				if type(es) == "table" and type(es.artillery) == "table" and type(es.artillery.default) == "table" then
					local def = es.artillery.default
					if type(def.particle_effect) == "string" and C._world_can_get("particles", def.particle_effect) then
						info.effect = def
					end
				end
				local ok = pcall(mgr.do_explosion, mgr, nil, boxed, info, nil, nil)
				if ok then return true end
			end
			return false
		end

		C._k25_clear_hazard_lights = function(state)
			local world = (type(state) == "table" and state.world) or C._k25_emp_light_world
			if C._k25_emp_light then
				C._world_destroy_unit_safe(world, C._k25_emp_light)
				C._k25_emp_light = nil
			end
			for i = 1, #C._k25_meteor_queue do
				local item = C._k25_meteor_queue[i]
				if item and item.light then
					C._world_destroy_unit_safe(item.world or world, item.light)
					item.light = nil
				end
			end
			for i = 1, #C._k25_light_queue do
				local item = C._k25_light_queue[i]
				if item and item.light then
					C._world_destroy_unit_safe(item.world or world, item.light)
					item.light = nil
				end
			end
		end

		C.step_k25_hazards = function(state, dt)
			if type(state) ~= "table" then return end
			local now = C.now_sec()
			local ea = rawget(_G, "EntityAux")

			-- E177 游走电磁风暴：本地 HUD 状态 + 进出边沿打断搓招 + 风暴圆心蓝紫脉冲光点
			local emp_c, emp_r = C.k25_emp_center(state)
			C._k25_emp_inside_local = false
			if emp_c and emp_r > 0 then
				local avs = C.all_alive_avatars(state)
				for i = 1, #avs do
					local u = avs[i]
					if C.health_master_state(state, u) ~= nil then
						local p = C._world_unit_pos(u)
						local inside = (p ~= nil and C._world_dist2d(p, emp_c) <= emp_r)
						if inside then C._k25_emp_inside_local = true end
						local prev = C._k25_emp_inside_by_unit[u] == true
						if inside ~= prev then
							C._k25_emp_inside_by_unit[u] = inside
							if type(ea) == "table" and type(ea.queue_command_master) == "function" then
								pcall(ea.queue_command_master, u, "character", "stratagems_disabled_area_changed")
							end
						end
					end
				end
				-- 维护风暴圆心视觉光效
				if state.world then
					local pulse = 3.0 + 1.5 * math.sin(now * 5.0)
					if not C._k25_emp_light or not C.unit_alive(C._k25_emp_light) then
						C._k25_emp_light = C._world_spawn_marker_light(state, emp_c, { 0.45 * pulse, 0.35 * pulse, 1.0 * pulse }, math.min(18, emp_r))
						C._k25_emp_light_world = state.world
					else
						local U = rawget(_G, "Unit")
						if type(U) == "table" and type(U.set_local_position) == "function" then
							pcall(U.set_local_position, C._k25_emp_light, 0, C._world_vec3(emp_c[1], emp_c[2], 0.8))
						end
					end
				end
			else
				if C._k25_emp_light then
					C._world_destroy_unit_safe(state.world or C._k25_emp_light_world, C._k25_emp_light)
					C._k25_emp_light = nil
				end
				if next(C._k25_emp_inside_by_unit) ~= nil then
					for u, was_in in pairs(C._k25_emp_inside_by_unit) do
						if was_in and C.unit_alive(u) and type(ea) == "table" and type(ea.queue_command_master) == "function" then
							pcall(ea.queue_command_master, u, "character", "stratagems_disabled_area_changed")
						end
					end
					C._k25_emp_inside_by_unit = {}
				end
			end

			if state.is_server ~= true then return end

			-- E178 周期陨石火雨（5~22m 环，1.5s 预警 + 地面红色预警光，真实 do_explosion 独立封顶半径 4.5m）
			local m_sec = math.floor(C.num("k25_meteor_sec", 0, 0, 90) + 0.5)
			if m_sec > 0 then
				if C._k25_meteor_next == nil then C._k25_meteor_next = now + m_sec end
				if now >= C._k25_meteor_next then
					C._k25_meteor_next = now + m_sec
					local cnt = math.floor(C.num("k25_meteor_cnt", 5, 2, 8) + 0.5)
					for i = 1, cnt do
						local pos = C._world_ground_pos(state, C._world_safe_ring_pos(state, 5.0, 22.0))
						local wlight = C._world_spawn_marker_light(state, pos, { 4.5, 0.8, 0.2 }, 5.0)
						C._k25_meteor_queue[#C._k25_meteor_queue + 1] = {
							pos = pos,
							fire_at = now + 1.5 + (i - 1) * 0.45,
							light = wlight,
							world = state.world,
						}
					end
				end
				for i = #C._k25_meteor_queue, 1, -1 do
					local item = C._k25_meteor_queue[i]
					if now >= item.fire_at then
						if item.light then
							C._world_destroy_unit_safe(item.world or state.world, item.light)
							item.light = nil
						end
						C._world_trigger_explosion(state, item.pos, 4.5, 450, { force = 15 })
						table.remove(C._k25_meteor_queue, i)
					end
				end
			else
				for i = 1, #C._k25_meteor_queue do
					if C._k25_meteor_queue[i].light then
						C._world_destroy_unit_safe(C._k25_meteor_queue[i].world or state.world, C._k25_meteor_queue[i].light)
					end
				end
				C._k25_meteor_next = nil
				C._k25_meteor_queue = {}
			end

			-- E179 周期野生静滞场（同场上限 <=3 团，can_get 校验，贴地 spawn_entity 传 position + upgrade_value）
			local s_sec = math.floor(C.num("k25_static_sec", 0, 0, 60) + 0.5)
			if s_sec > 0 then
				for i = #C._k25_static_units, 1, -1 do
					local rec = C._k25_static_units[i]
					if now >= rec.expire_at then
						table.remove(C._k25_static_units, i)
					end
				end
				if C._k25_static_next == nil then C._k25_static_next = now + s_sec end
				if now >= C._k25_static_next then
					C._k25_static_next = now + s_sec
					if #C._k25_static_units < 3 then
						local path = "gameobjects/gameobject_static_field"
						if C._world_can_get("unit", path) then
							local dur = (tostring(C.p("k25_static_dur", "s15")) == "s30") and 30 or 15
							local gpos = C._world_ground_pos(state, C._world_safe_ring_pos(state, 4.0, 18.0))
							local vpos = C._world_vec3(gpos[1], gpos[2], gpos[3] or 0)
							local v3a = rawget(_G, "Vector3Aux")
							local boxed = (type(v3a) == "table" and type(v3a.box) == "function")
								and v3a.box({ x = 0, y = 0, z = 0 }, vpos)
								or { x = gpos[1], y = gpos[2], z = gpos[3] or 0 }
							local init_data = {
								position = boxed,
								upgrade_value = (dur == 30) and 3 or 0,
							}
							local spawned = nil
							local es = state.entity_spawner
							local Q = rawget(_G, "Quaternion")
							local rot = (type(Q) == "table" and type(Q.identity) == "function") and Q.identity() or nil
							if type(es) == "table" and type(es.spawn_entity) == "function" then
								local ok_s, u = pcall(es.spawn_entity, es, path, vpos, rot, nil, init_data)
								if ok_s then spawned = u end
							elseif type(state.spawn_manager) == "table" and type(state.spawn_manager.queue_spawn) == "function" then
								pcall(state.spawn_manager.queue_spawn, state.spawn_manager, path, vpos, rot, init_data, nil, nil, false)
							end
							C._k25_static_units[#C._k25_static_units + 1] = { pos = gpos, unit = spawned, expire_at = now + dur }
						end
					end
				end
			else
				C._k25_static_next = nil
				C._k25_static_units = {}
			end

			-- E180 周期随机落雷（1.5s 预警 + 青白地面光，真实 do_explosion 附带 flashbang_stun）
			local l_sec = math.floor(C.num("k25_lightning_sec", 0, 0, 60) + 0.5)
			if l_sec > 0 then
				if C._k25_light_next == nil then C._k25_light_next = now + l_sec end
				if now >= C._k25_light_next then
					C._k25_light_next = now + l_sec
					local pos = C._world_ground_pos(state, C._world_safe_ring_pos(state, 4.0, 18.0))
					local wlight = C._world_spawn_marker_light(state, pos, { 0.8, 3.0, 5.0 }, 4.0)
					C._k25_light_queue[#C._k25_light_queue + 1] = {
						pos = pos,
						fire_at = now + 1.5,
						light = wlight,
						world = state.world,
					}
				end
				for i = #C._k25_light_queue, 1, -1 do
					local item = C._k25_light_queue[i]
					if now >= item.fire_at then
						if item.light then
							C._world_destroy_unit_safe(item.world or state.world, item.light)
							item.light = nil
						end
						local W = rawget(_G, "World")
						local fx = "effects/generated/tesla_lightning"
						if state.world and type(W) == "table" and type(W.create_particles) == "function" and C._world_can_get("particles", fx) then
							pcall(W.create_particles, state.world, fx, C._world_vec3(item.pos[1], item.pos[2], item.pos[3] or 0))
						end
						C._world_trigger_explosion(state, item.pos, 3.2, 320, { force = 10, stun = true })
						table.remove(C._k25_light_queue, i)
					end
				end
			else
				for i = 1, #C._k25_light_queue do
					if C._k25_light_queue[i].light then
						C._world_destroy_unit_safe(C._k25_light_queue[i].world or state.world, C._k25_light_queue[i].light)
					end
				end
				C._k25_light_next = nil
				C._k25_light_queue = {}
			end

			-- E181 周期地壳大地震（无伤震倒站立未趴地/未坐车/非危险状态潜兵，带震屏反馈，可选震晕常规敌人）
			local q_sec = math.floor(C.num("k25_quake_sec", 0, 0, 90) + 0.5)
			if q_sec > 0 then
				if C._k25_quake_next == nil then C._k25_quake_next = now + q_sec end
				if now >= C._k25_quake_next then
					local q_dur = math.floor(C.num("k25_quake_dur", 4, 2, 8) + 0.5)
					C._k25_quake_next = now + q_sec
					C._k25_quake_end = now + q_dur
					-- 地震震屏反馈（尊重无震屏防晕开关）
					if not C._world_no_shake_active() then
						local cm = rawget(_G, "CameraManager")
						if type(cm) == "table" and type(cm.add_shake) == "function" then
							pcall(cm.add_shake, cm, { amplitude = { x = 0.28, y = 0.28 }, duration = math.min(2.5, q_dur * 0.5), frequency = 14 })
						end
					end
					local U = rawget(_G, "Unit")
					local avs = C.all_alive_avatars(state)
					for i = 1, #avs do
						local u = avs[i]
						local m_hs = C.health_master_state(state, u)
						local s_hs = C.health_slave_state(state, u)
						local hs = m_hs or s_hs
						local dodging = type(hs) == "table" and hs.is_dodging == true
						local downed = type(hs) == "table" and hs.is_downed == true
						local dead = type(hs) == "table" and hs.is_dead == true
						local seated = type(C.is_unit_seated) == "function" and C.is_unit_seated(state, u)
						local has_mover = true
						if type(U) == "table" and type(U.mover) == "function" then
							local ok_m, mv = pcall(U.mover, u)
							has_mover = ok_m and mv ~= nil
						end
						local forbidden_state = false
						if m_hs ~= nil then
							local cs = (type(C.comp_master_state) == "function" and C.comp_master_state(state, "character", u))
								or (type(ea) == "table" and type(ea.state_master) == "function" and select(2, pcall(ea.state_master, u, "character")))
								or nil
							if type(cs) == "table" then
								if cs.has_extracted then forbidden_state = true end
								if cs.current_carry_unit and C.unit_alive(cs.current_carry_unit) then forbidden_state = true end
								if type(cs.interactor_state) == "table" and cs.interactor_state.busy then forbidden_state = true end
								local sname = (type(cs.current_state) == "string" and cs.current_state)
									or (type(C.state_name) == "function" and C.state_name(cs.current_state))
									or nil
								if sname and type(C.KNOCKDOWN_FORBIDDEN_STATES) == "table" and C.KNOCKDOWN_FORBIDDEN_STATES[sname] then
									forbidden_state = true
								end
							end
						end
						if (not dodging) and (not downed) and (not dead) and (not seated) and has_mover and (not forbidden_state) then
							if m_hs ~= nil then
								if type(ea) == "table" and type(ea.queue_command_master) == "function" then
									pcall(ea.queue_command_master, u, "character", "do_knockdown")
								end
							else
								-- 远端客机：严禁 queue_command("status","add_status")，走 rpc_add_status_request("regular_knockdown")
								local em = state.entity_manager
								local scomp = type(em) == "table" and em.components and em.components.status or nil
								local owner = (type(ea) == "table" and type(ea.owner) == "function" and select(2, pcall(ea.owner, u)))
									or (type(s_hs) == "table" and s_hs.owner_peer_id) or nil
								if type(scomp) == "table" and type(scomp.trigger_rpc_event_to) == "function" and owner ~= nil then
									pcall(scomp.trigger_rpc_event_to, scomp, owner, "rpc_add_status_request", u, "regular_knockdown")
								end
							end
						end
					end
					if C.on("k25_quake_stun_on", true) and type(state.entity_manager) == "table" and type(state.entity_manager.get_slave_entities) == "function" then
						local ok_e, enemies = pcall(state.entity_manager.get_slave_entities, state.entity_manager, "enemy")
						if ok_e and type(enemies) == "table" and type(ea) == "table" and type(ea.queue_command_master) == "function" then
							for eu in pairs(enemies) do
								if C.unit_alive(eu) then
									pcall(ea.queue_command_master, eu, "status", "add_status", "flashbang_stun")
								end
							end
						end
					end
				end
			else
				C._k25_quake_next = nil
				C._k25_quake_end = 0
			end
		end

		-- ============================================================ K26 E182：动快停慢 SUPERHOT（仅单人/本地同屏）
		C._k26_has_remote_player = function(state)
			if type(state) ~= "table" then return false end
			if state.is_server == false then return true end
			if type(state.players) == "table" then
				for _, p in ipairs(state.players) do
					if type(p) == "table" then
						if p.is_remote == true or p.local_player == false then return true end
						local go = p.player_go
						if go ~= nil then
							local exists = true
							if type(go.exists) == "function" then
								local ok_e, ex = pcall(go.exists, go)
								exists = ok_e and ex == true
							end
							if exists and type(go.owned) == "function" then
								local ok_o, own = pcall(go.owned, go)
								if ok_o and own == false then return true end
							end
						end
					end
				end
			end
			local net = rawget(_G, "Network")
			if type(net) == "table" and type(net.peers) == "function" then
				local ok_p, peers = pcall(net.peers)
				if ok_p and type(peers) == "table" and next(peers) ~= nil then
					return true
				end
			end
			return false
		end

		C._k26_vec_len = function(v)
			if v == nil then return 0 end
			local V3 = rawget(_G, "Vector3")
			if type(V3) == "table" and type(V3.length) == "function" then
				local ok, l = pcall(V3.length, v)
				if ok and type(l) == "number" then return l end
			end
			if type(v) == "table" then
				local x = tonumber(v.x) or tonumber(v[1]) or 0
				local y = tonumber(v.y) or tonumber(v[2]) or 0
				local z = tonumber(v.z) or tonumber(v[3]) or 0
				return math.sqrt(x * x + y * y + z * z)
			end
			return 0
		end

		C._k26_unit_is_active = function(state, u)
			local hs = C.health_master_state(state, u)
			if type(hs) == "table" and (hs.is_dodging == true or hs.is_moving == true or hs.is_firing == true) then
				return true
			end
			local ea = rawget(_G, "EntityAux")
			local cs = (type(C.comp_master_state) == "function" and C.comp_master_state(state, "character", u))
				or (type(ea) == "table" and type(ea.state_master) == "function" and select(2, pcall(ea.state_master, u, "character")))
				or (type(ea) == "table" and type(ea.state) == "function" and select(2, pcall(ea.state, u, "character")))
				or nil
			if type(cs) == "table" then
				if type(cs.mover_state) == "table" then
					if C._k26_vec_len(cs.mover_state.velocity) > 0.15 then return true end
					if C._k26_vec_len(cs.mover_state.movement) > 0.05 then return true end
				end
				if type(cs.input) == "table" then
					if cs.input.fire == true or cs.input.melee == true or cs.input.dodge == true then return true end
					if C._k26_vec_len(cs.input.movement) > 0.05 then return true end
				end
				if (tonumber(cs.wanted_move_speed) or 0) > 0.15 then return true end
				local sname = (type(cs.current_state) == "string" and cs.current_state)
					or (type(C.state_name) == "function" and C.state_name(cs.current_state))
					or ""
				if sname:find("Dodge", 1, true) or sname:find("Sprint", 1, true)
					or sname:find("Melee", 1, true) or sname:find("Reload", 1, true) then
					return true
				end
			end
			-- 正在开火/蓄力武器也视为动作中
			if type(ea) == "table" and type(ea.state_master) == "function" then
				local ok_i, inv = pcall(ea.state_master, u, "inventory")
				if ok_i and type(inv) == "table" and inv.active_weapon and C.unit_alive(inv.active_weapon) then
					local ok_w, ws = pcall(ea.state_master, inv.active_weapon, "weapon")
					if ok_w and type(ws) == "table" and (ws.firing_auto == true or ws.firing_single == true or ws.charging == true) then
						return true
					end
				end
			end
			return false
		end

		C.step_k26_superhot = function(state, dt)
			local mode = tostring(C.p("time_mode", "fixed"))
			if mode ~= "superhot" then
				if C._k26_superhot_active then
					_G.TIME_SCALE = 1.0
					C._k26_superhot_active = false
					C._k26_superhot_cur = 1.0
				end
				return
			end
			-- 联机有远端玩家强制归 1.0 防断线（踩坑 #11，审查红线 #6）
			if C._k26_has_remote_player(state) then
				_G.TIME_SCALE = 1.0
				C._k26_superhot_active = true
				C._k26_superhot_cur = 1.0
				return
			end
			local min_scale = C.num("k26_superhot_min", 0.25, 0.15, 0.50)
			local moving = false
			local avs = C.all_alive_avatars(state)
			for i = 1, #avs do
				if C._k26_unit_is_active(state, avs[i]) then
					moving = true
					break
				end
			end
			local target = moving and 1.0 or min_scale
			local step = math.min(1.0, ((type(dt) == "number" and dt > 0) and dt or 0.016) * 10.0)
			C._k26_superhot_cur = C._k26_superhot_cur + (target - C._k26_superhot_cur) * step
			_G.TIME_SCALE = C._k26_superhot_cur
			C._k26_superhot_active = true
		end

		-- ============================================================ K26 E183：血月夜魔
		C.k26_is_night = function(state)
			if not C.on("k26_bloodmoon_on", false) then return false, false end
			local tod = tostring(C.p("tod_mode", "vanilla"))
			if tod == "night" or tod == "ghost_town" then return true, true end
			if tod == "day" or tod == "dawn" then return true, false end
			-- 周期停电或昼夜循环（未选昼夜模式时自动按 120s 昼夜循环）
			local cyc = math.floor(C.num("tod_cycle_sec", 120, 40, 300) + 0.5)
			local phase = (C._world_mission_time() % cyc) / cyc
			return true, (phase >= 0.5)
		end

		if type(C.add_enemy_speed_contrib) == "function" then
			C.add_enemy_speed_contrib("k26_bloodmoon", function(state, unit)
				local on, is_night = C.k26_is_night(state)
				if not on then return 1.0 end
				return is_night and C.num("k26_bm_night_spd", 1.3, 1.0, 1.8) or C.num("k26_bm_day_mult", 0.85, 0.60, 1.00)
			end, function()
				return C.on("k26_bloodmoon_on", false)
			end)
		end

		-- 真实 "damage" 总线：敌军打潜兵或载具增减伤
		bus.add("damage", "k26_bloodmoon", function(state, victim, data, comp)
			if type(data) ~= "table" or data._hb_internal then return 1.0 end
			local tgt_ok = C.is_player(victim) or (type(C.is_vehicle) == "function" and C.is_vehicle(victim))
			if not tgt_ok then return 1.0 end
			local attacker = data.owner_unit or data.attacker_unit
			if not attacker or not C.is_enemy(attacker) then return 1.0 end
			local on, is_night = C.k26_is_night(state)
			if not on then return 1.0 end
			return is_night and C.num("k26_bm_night_dmg", 1.3, 1.0, 2.0) or C.num("k26_bm_day_mult", 0.85, 0.60, 1.00)
		end, function()
			return C.on("k26_bloodmoon_on", false)
		end)

		if type(C.add_pacing_contrib) == "function" then
			C.add_pacing_contrib("k26_bloodmoon", function(state)
				local on, is_night = C.k26_is_night(state)
				if on and is_night then
					return { patrol_interval = C.num("k26_bm_night_patrol", 0.5, 0.3, 1.0) }
				end
				return nil
			end)
		end

		-- ============================================================ K26 E184：赛博霓虹夜战
		C._k26_clear_neon_lights = function(state)
			local world = (type(state) == "table" and state.world) or C._k26_neon_world
			for u, lu in pairs(C._k26_neon_lights) do
				C._world_destroy_unit_safe(world, lu)
				C._k26_neon_lights[u] = nil
				C._k26_neon_params[u] = nil
			end
			C._k26_neon_world = nil
		end

		C._k26_apply_neon_light_props = function(lu, idx, rad, glow)
			local U = rawget(_G, "Unit")
			local L = rawget(_G, "Light")
			if type(U) == "table" and type(U.light) == "function" and type(L) == "table" then
				local ok_l, lt = pcall(U.light, lu, 0)
				if ok_l and lt then
					local rgb = C.K26_NEON_COLORS[((idx - 1) % #C.K26_NEON_COLORS) + 1]
					if type(L.set_type) == "function" then pcall(L.set_type, lt, "omni") end
					if type(L.set_casts_shadows) == "function" then pcall(L.set_casts_shadows, lt, false) end
					if type(L.set_falloff_end) == "function" then pcall(L.set_falloff_end, lt, rad) end
					if type(L.set_color_filter) == "function" then
						pcall(L.set_color_filter, lt, C._world_vec3(rgb[1] * glow, rgb[2] * glow, rgb[3] * glow))
					end
				end
			end
		end

		C.step_k26_neon = function(state)
			if not C.on("k26_neon_on", false) then
				if next(C._k26_neon_lights) ~= nil then C._k26_clear_neon_lights(state) end
				return
			end
			local rad = math.floor(C.num("k26_neon_r", 8, 4, 12) + 0.5)
			local glow = math.floor(C.num("k26_neon_glow", 4, 1, 8) + 0.5)
			local avs = C.all_alive_avatars(state)
			local seen = {}
			local W = rawget(_G, "World")
			local U = rawget(_G, "Unit")
			local can_flare = C._world_can_get("unit", "units/lights/flare_01")
			for idx = 1, #avs do
				local u = avs[idx]
				seen[u] = true
				local pos = C._world_unit_pos(u)
				if pos and state.world and can_flare and type(W) == "table" and type(W.spawn_unit) == "function" then
					local lu = C._k26_neon_lights[u]
					local px = tonumber(pos.x) or tonumber(pos[1]) or 0
					local py = tonumber(pos.y) or tonumber(pos[2]) or 0
					local pz = (tonumber(pos.z) or tonumber(pos[3]) or 0) + 0.6
					if not lu or not C.unit_alive(lu) then
						local ok_s, spawned = pcall(W.spawn_unit, state.world, "units/lights/flare_01", C._world_vec3(px, py, pz))
						if ok_s and spawned ~= nil then
							lu = spawned
							C._k26_neon_lights[u] = lu
							C._k26_neon_world = state.world
							C._k26_apply_neon_light_props(lu, idx, rad, glow)
							C._k26_neon_params[u] = { rad = rad, glow = glow, idx = idx }
						end
					else
						if type(U) == "table" and type(U.set_local_position) == "function" then
							pcall(U.set_local_position, lu, 0, C._world_vec3(px, py, pz))
						end
						-- 局内拖动滑条时实时更新半径与亮度
						local prev_p = C._k26_neon_params[u]
						if not prev_p or prev_p.rad ~= rad or prev_p.glow ~= glow or prev_p.idx ~= idx then
							C._k26_apply_neon_light_props(lu, idx, rad, glow)
							C._k26_neon_params[u] = { rad = rad, glow = glow, idx = idx }
						end
					end
				end
			end
			for u, lu in pairs(C._k26_neon_lights) do
				if not seen[u] then
					C._world_destroy_unit_safe(state.world or C._k26_neon_world, lu)
					C._k26_neon_lights[u] = nil
					C._k26_neon_params[u] = nil
				end
			end
		end

		-- ============================================================ K26 E185：尸体与残骸持久留存（尸山血海）
		C._k26_is_corpse_eligible = function(unit)
			if not unit then return false end
			if C.is_enemy(unit) or C.is_player(unit) then return true end
			if type(C.is_vehicle) == "function" and C.is_vehicle(unit) then return true end
			return false
		end

		C._k26_corpse_should_extend = function(unit)
			local keep = math.floor(C.num("k26_corpse_sec", 5, 5, 120) + 0.5)
			if keep <= 5 or not C._k26_is_corpse_eligible(unit) then return nil end
			local state = C.current_game_state()
			-- 报复关自动豁免防占并发槽卡波（踩坑 #23）
			local mtype = (type(C.mission_type) == "function") and C.mission_type(state) or "mission"
			if mtype == "genocide" or mtype == "provinggrounds_genocide_map" then return nil end
			return keep
		end

		C._k26_track_corpse = function(dm_self, unit)
			local cap = math.floor(C.num("k26_corpse_cap", 45, 20, 60) + 0.5)
			local list = C._k26_corpse_list
			local decays = type(dm_self) == "table" and dm_self.decays or nil
			local pdecays = type(dm_self) == "table" and dm_self.predicted_decays or nil
			local already = false
			-- 清理已结束腐烂或失效的条目，并按 unit 去重
			for i = #list, 1, -1 do
				local item = list[i]
				if item == unit then
					already = true
				else
					local in_tbl = (type(decays) == "table" and decays[item] ~= nil)
						or (type(pdecays) == "table" and pdecays[item] ~= nil)
					if not in_tbl or not C.unit_alive(item) then
						table.remove(list, i)
					end
				end
			end
			if not already then
				list[#list + 1] = unit
			end
			while #list > cap do
				local oldest = table.remove(list, 1)
				if oldest and oldest ~= unit then
					local in_tbl = (type(decays) == "table" and decays[oldest] ~= nil)
						or (type(pdecays) == "table" and pdecays[oldest] ~= nil)
					if in_tbl or C.unit_alive(oldest) then
						if type(dm_self) == "table" and type(dm_self.remove_unit) == "function" then
							pcall(dm_self.remove_unit, dm_self, oldest)
						end
						if type(decays) == "table" then decays[oldest] = nil end
						if type(pdecays) == "table" then pdecays[oldest] = nil end
					end
				end
			end
		end

		C._wrap_k26_decay_manager = function(dm)
			if type(dm) ~= "table" then return false end
			if rawget(dm, "_hb_ctl_k26_corpse") then return true end
			local hooked = false
			-- 原版签名：DecayManager.decay(self, unit, delay, duration)
			if type(dm.decay) == "function" then
				local orig_d = dm.decay
				dm.decay = function(self, unit, delay, duration, ...)
					local keep = C._k26_corpse_should_extend(unit)
					if keep ~= nil then
						local r = { pcall(orig_d, self, unit, keep, duration, ...) }
						if not r[1] then error(r[2], 0) end
						pcall(C._k26_track_corpse, self, unit)
						return unpack(r, 2, table.maxn(r))
					end
					return orig_d(self, unit, delay, duration, ...)
				end
				hooked = true
			end
			-- 原版签名：DecayManager.predict_decay(self, unit, distance, delay, duration)
			if type(dm.predict_decay) == "function" then
				local orig_pd = dm.predict_decay
				dm.predict_decay = function(self, unit, distance, delay, duration, ...)
					local keep = C._k26_corpse_should_extend(unit)
					if keep ~= nil then
						local r = { pcall(orig_pd, self, unit, distance, keep, duration, ...) }
						if not r[1] then error(r[2], 0) end
						pcall(C._k26_track_corpse, self, unit)
						return unpack(r, 2, table.maxn(r))
					end
					return orig_pd(self, unit, distance, delay, duration, ...)
				end
				hooked = true
			end
			if hooked then
				dm._hb_ctl_k26_corpse = true
				C.log("装上了：DecayManager.decay/predict_decay (k26_corpse)", "INFO")
			end
			return hooked
		end

		-- ============================================================ K26 E186：气候与光影动态轮盘
		C._k26_clear_weather_fx = function()
			if not C._k26_weather_applied then return end
			local cm = rawget(_G, "CameraManager")
			if type(cm) == "table" and type(cm.remove_camera_particle) == "function" then
				pcall(cm.remove_camera_particle, cm, "hb_cmod_weather")
			end
			C._k26_weather_applied = false
		end

		C.step_k26_weather_cycle = function(state)
			local cyc = math.floor(C.num("k26_weather_cycle", 0, 0, 120) + 0.5)
			if cyc <= 0 then
				C._k26_clear_weather_fx()
				C._k26_weather_next = nil
				C._k26_weather_active_fx = nil
				return
			end
			if C._k26_weather_pool == nil then
				local pool = { "clear" }
				for i = 1, #C.K26_WEATHER_CANDIDATES do
					local fx = C.K26_WEATHER_CANDIDATES[i]
					if C._world_can_get("particles", fx) then
						pool[#pool + 1] = fx
					end
				end
				C._k26_weather_pool = pool
			end
			local now = C.now_sec()
			if C._k26_weather_next == nil then C._k26_weather_next = now + cyc end
			if now >= C._k26_weather_next then
				C._k26_weather_next = now + cyc
				local pool = C._k26_weather_pool
				C._k26_weather_idx = (C._k26_weather_idx % #pool) + 1
				local fx = pool[C._k26_weather_idx]
				C._k26_weather_active_fx = fx
				-- 与固定天气选项协同：仅当 weather == "vanilla" 时由轮盘驱动 CameraManager 镜头粒子
				if tostring(C.p("weather", "vanilla")) == "vanilla" then
					local cm = rawget(_G, "CameraManager")
					if type(cm) == "table" then
						if type(cm.remove_camera_particle) == "function" then
							pcall(cm.remove_camera_particle, cm, "hb_cmod_weather")
						end
						if fx ~= "clear" and type(cm.add_camera_particle) == "function" then
							pcall(cm.add_camera_particle, cm, "hb_cmod_weather", fx)
							C._k26_weather_applied = true
						else
							C._k26_weather_applied = false
						end
					end
				end
			end
		end

		-- ============================================================ HUD 提示（电磁风暴 / 陨石 / 落雷 / 地震 / 血月）
		bus.hud_add("k25_k26_world", 190, function(state, now)
			local lines = {}
			if C._k25_emp_inside_local then
				lines[#lines + 1] = { "处于游走电磁风暴中（禁止战备）", C._world_color(255, 130, 190, 255) }
			end
			if #C._k25_meteor_queue > 0 then
				lines[#lines + 1] = { "警告：行星陨石火雨来袭！", C._world_color(255, 255, 110, 70) }
			end
			if #C._k25_light_queue > 0 then
				lines[#lines + 1] = { "警告：高空落雷预警！", C._world_color(255, 170, 225, 255) }
			end
			if (C._k25_quake_end or 0) > now then
				lines[#lines + 1] = { "地壳大地震！快趴下！", C._world_color(255, 255, 190, 80) }
			end
			local bm_on, is_night = C.k26_is_night(state)
			if bm_on then
				lines[#lines + 1] = is_night
					and { "血月降临（敌军狂暴）", C._world_color(255, 255, 70, 70) }
					or { "白昼庇护（敌军削弱）", C._world_color(255, 210, 235, 170) }
			end
			return #lines > 0 and lines or nil
		end)

		-- ============================================================ 生命周期：幂等补装 & 跨局清理
		C.install_world_hooks = function()
			C._wrap_k25_emp_area(rawget(_G, "StratagemsDisabledAreaComponent"))
			C._wrap_k26_decay_manager(rawget(_G, "DecayManager"))
		end

		C.reset_world = function()
			local state = C.current_game_state()
			-- 退局还原物理重力 -18 与 TIME_SCALE = 1.0（踩坑 #21）
			if C._k25_grav_applied ~= nil and C._k25_grav_applied ~= -18.0 then
				local PW = rawget(_G, "PhysicsWorld")
				local pw = C._world_get_pw(state) or C._k25_grav_pw
				if pw ~= nil and type(PW) == "table" and type(PW.set_gravity) == "function" then
					pcall(PW.set_gravity, pw, C._world_vec3(0, 0, -18.0))
				end
			end
			if C._k26_superhot_active then
				_G.TIME_SCALE = 1.0
			end
			C._k25_clear_hazard_lights(state)
			C._k26_clear_neon_lights(state)
			C._k26_clear_weather_fx()
			C._k25_grav_applied = nil
			C._k25_grav_pw = nil
			C._k25_emp_inside_local = false
			C._k25_emp_inside_by_unit = {}
			C._k25_emp_light = nil
			C._k25_emp_light_world = nil
			C._k25_meteor_next = nil
			C._k25_meteor_queue = {}
			C._k25_static_next = nil
			C._k25_static_units = {}
			C._k25_light_next = nil
			C._k25_light_queue = {}
			C._k25_quake_next = nil
			C._k25_quake_end = 0
			C._k26_superhot_active = false
			C._k26_superhot_cur = 1.0
			C._k26_corpse_list = {}
			C._k26_weather_pool = nil
			C._k26_weather_idx = 0
			C._k26_weather_next = nil
			C._k26_weather_active_fx = nil
		end

		C.tick_world = function(state, dt)
			if not C._hooks_due or C._hooks_due("world", dt) then
				C.install_world_hooks()
			end
			if C._idle_skip and C._idle_skip("world") then return end
			if type(state) ~= "table" or state.generated_level == nil then return end
			C.step_k25_gravity(state)
			C.step_k25_hazards(state, dt)
			C.step_k26_superhot(state, dt)
			C.step_k26_neon(state)
			C.step_k26_weather_cycle(state)
		end

		bus.on_tick("controls_world", C.tick_world)
		bus.on_reset("controls_world", C.reset_world)
	end
end
