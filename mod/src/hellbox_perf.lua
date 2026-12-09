-- [hellbox perf] 纯客户端画面性能优化（联机房主与客机均热生效，不影响战斗与平衡）。
--
-- 配置来源：
--   1. 初始值由 build.py 编译时填入 "@HELLBOX_PERF@"；
--   2. 运行时每 0.5 秒检查 %APPDATA%/Arrowhead/Helldivers/hellbox/perf.txt（HBPERF1），改动立即生效。
--
-- 总开关 enabled=0 时一切恢复原版：
--   - render_settings 还原为玩家原值（绝不调用 save_user_settings，不改动 user_settings.config）；
--   - ShadingEnvironment 覆盖停止，下一帧 blend 自动回到原版；
--   - 隐藏的天气镜头粒子自动重新挂回，ScatterSystem 观察点自动归位。
do
	local G = HellBoxPerf or {}

	HellBoxPerf = G
	G.cfg = G.cfg or "@HELLBOX_PERF@"
	G.orig_render = G.orig_render or {}
	G.applied_render = G.applied_render or {}
	G.cam_wanted = G.cam_wanted or {}
	G.hooked = G.hooked or {}

	local POLL_INTERVAL = 1.5
	local SCORCH_TYPES = {
		airstrike = true,
		artillery = true,
		explosion = true,
		satchel = true,
		plasma = true,
	}
	-- 保留 bug_spawn / bug_spawn_large（虫子钻地预警）与 flamethrower（火焰区域）
	local HIT_FX_TYPES = {
		projectile = true,
		projectile_heavy = true,
		laser = true,
		shrapnel = true,
		footstep = true,
		footstep_sprint = true,
		footstep_bug = true,
		footstep_bug_tank = true,
		footstep_mech = true,
		footstep_soldier_left = true,
		footstep_initiate_left = true,
		footstep_initiate_right = true,
		crawl = true,
		move_dive = true,
		jumppack_land = true,
	}
	local RENDER_FALLBACKS = {
		particles_local_lighting = true,
		particles_receive_shadows = true,
		particles_tessellation = true,
		particles_cast_shadows = false,
		local_lights_cast_shadows = true,
		g_tessellation = 1,
	}

	local function opt(key)
		local c = G.cfg
		return type(c) == "table" and c[key] == "1"
	end

	local function perf_path()
		if not G._path then
			local appdata = os.getenv and os.getenv("APPDATA")
			if appdata then
				G._path = appdata .. "/Arrowhead/Helldivers/hellbox/perf.txt"
			end
		end
		return G._path
	end

	local function set_render_var(key, val)
		local s = tostring(val)
		if G.applied_render[key] == s then
			return
		end
		if G.orig_render[key] == nil then
			local ok, cur = pcall(Application.user_setting, "render_settings", key)
			if ok and cur ~= nil then
				G.orig_render[key] = cur
			else
				G.orig_render[key] = RENDER_FALLBACKS[key]
			end
		end
		if pcall(Application.set_renderer_setting, key, s) then
			G.applied_render[key] = s
		end
	end

	local function restore_render_var(key)
		if G.orig_render[key] == nil then
			return
		end
		local s = tostring(G.orig_render[key])
		if G.applied_render[key] == s then
			return
		end
		if pcall(Application.set_renderer_setting, key, s) then
			G.applied_render[key] = s
		end
	end

	local function sync_render_settings()
		if not rawget(_G, "Application") or not Application.set_renderer_setting then
			return
		end
		if opt("light_particles") then
			set_render_var("particles_local_lighting", false)
			set_render_var("particles_receive_shadows", false)
			set_render_var("particles_tessellation", false)
			set_render_var("particles_cast_shadows", false)
		else
			restore_render_var("particles_local_lighting")
			restore_render_var("particles_receive_shadows")
			restore_render_var("particles_tessellation")
			restore_render_var("particles_cast_shadows")
		end
		if opt("no_local_shadows") then
			set_render_var("local_lights_cast_shadows", false)
		else
			restore_render_var("local_lights_cast_shadows")
		end
		if opt("no_tessellation") then
			set_render_var("g_tessellation", 0)
		else
			restore_render_var("g_tessellation")
		end
	end

	local function sync_weather_particles()
		local cm = G.cam_mgr
		if type(cm) ~= "table" or not cm.camera_particles then
			return
		end
		if opt("no_weather_fx") then
			if G._orig_remove_cam_particle then
				local to_remove = {}
				for id in pairs(cm.camera_particles) do
					to_remove[#to_remove + 1] = id
				end
				for i = 1, #to_remove do
					pcall(G._orig_remove_cam_particle, cm, to_remove[i])
				end
			end
		else
			if G._orig_add_cam_particle then
				for id, info in pairs(G.cam_wanted) do
					if not cm.camera_particles[id] and info.effect then
						pcall(G._orig_add_cam_particle, cm, id, info.effect, info.scale)
					end
				end
			end
		end
	end

	local function poll_config()
		local p = perf_path()
		if not p then
			return
		end
		local f = io.open(p, "rb")
		if not f then
			return
		end
		local text = f:read("*a") or ""
		f:close()
		if text == G._last_text then
			return
		end
		G._last_text = text
		if not text:match("^HBPERF1") then
			return
		end
		local next_cfg = {}
		for line in text:gmatch("[^\r\n]+") do
			local k, v = line:match("^([%w_]+)=(.*)$")
			if k then
				next_cfg[k] = v
			end
		end
		G.cfg = next_cfg
		sync_render_settings()
		sync_weather_particles()
	end

	local PERF_SE_KEYS = {
		"fog_depth_range",
		"dust_opacity",
		"vignette_opacity",
		"cloud_shadow_opacity",
		"color_grading_enabled",
	}
	local FOG_FAR = { 10000, 20000 }

	-- 延迟安装各个模块的 Hook（兼容不同脚本加载时机）
	local function ensure_hooks()
		-- 1. ViewportProxy.render：走官方 variable_values 机制在 blend 后、apply 前覆盖雾/扬尘/暗角/云影/色彩分级，调用后即还原
		if not G.hooked.viewport and rawget(_G, "ViewportProxy") and type(ViewportProxy.render) == "function" then
			local orig_render = ViewportProxy.render
			local saved_v, saved_t = {}, {}
			local scratch_vv, scratch_vt = {}, {}
			local n_se_keys = #PERF_SE_KEYS
			ViewportProxy.render = function(self, ...)
				local c = G.cfg
				if type(c) == "table" and self and self.active and self.shading_environment then
					local want_fog = c.no_fog == "1"
					local want_post = c.no_post_overlay == "1"
					local want_shade = c.light_shading == "1"
					if want_fog or want_post or want_shade then
						local had_vv = self.variable_values ~= nil
						local had_vt = self.value_types ~= nil
						local vv = self.variable_values
						local vt = self.value_types
						if not vv then
							vv = scratch_vv
							self.variable_values = vv
						end
						if not vt then
							vt = scratch_vt
							self.value_types = vt
						end
						for i = 1, n_se_keys do
							local k = PERF_SE_KEYS[i]
							saved_v[i] = vv[k]
							saved_t[i] = vt[k]
						end
						if want_fog then
							vv.fog_depth_range = FOG_FAR
							vt.fog_depth_range = "vector2"
						end
						if want_post then
							vv.dust_opacity = 0
							vt.dust_opacity = "scalar"
							vv.vignette_opacity = 0
							vt.vignette_opacity = "scalar"
						end
						if want_shade then
							vv.cloud_shadow_opacity = 0
							vt.cloud_shadow_opacity = "scalar"
							vv.color_grading_enabled = 0
							vt.color_grading_enabled = "scalar"
						end
						local r1, r2 = orig_render(self, ...)
						for i = 1, n_se_keys do
							local k = PERF_SE_KEYS[i]
							vv[k] = saved_v[i]
							vt[k] = saved_t[i]
							saved_v[i] = nil
							saved_t[i] = nil
						end
						if not had_vv then
							self.variable_values = nil
						end
						if not had_vt then
							self.value_types = nil
						end
						return r1, r2
					end
				end
				return orig_render(self, ...)
			end
			G.hooked.viewport = true
		end

		-- 2. CameraShaker.update：去除镜头晃动（保持返回 TempTable 契约，热开热关零副作用）
		if not G.hooked.shaker and rawget(_G, "CameraShaker") and type(CameraShaker.update) == "function" then
			local orig_update = CameraShaker.update
			CameraShaker.update = function(self, ...)
				local res = orig_update(self, ...)
				if opt("no_shake") and type(res) == "table" then
					res.x = 0
					res.y = 0
				end
				return res
			end
			G.hooked.shaker = true
		end

		-- 3. CameraManager：天气/镜头粒子 + ScatterSystem 地表草丛
		if not G.hooked.camera and rawget(_G, "CameraManager") and type(CameraManager.update) == "function" then
			local orig_add = CameraManager.add_camera_particle
			local orig_remove = CameraManager.remove_camera_particle
			local orig_term = CameraManager.terminate
			local orig_cam_update = CameraManager.update
			G._orig_add_cam_particle = orig_add
			G._orig_remove_cam_particle = orig_remove

			if type(orig_add) == "function" then
				CameraManager.add_camera_particle = function(self, id, effect, scale)
					G.cam_mgr = self
					if id ~= nil then
						G.cam_wanted[id] = { effect = effect, scale = scale }
					end
					if opt("no_weather_fx") then
						return
					end
					return orig_add(self, id, effect, scale)
				end
			end

			if type(orig_remove) == "function" then
				CameraManager.remove_camera_particle = function(self, id)
					G.cam_mgr = self
					if id ~= nil then
						G.cam_wanted[id] = nil
					end
					return orig_remove(self, id)
				end
			end

			if type(orig_term) == "function" then
				CameraManager.terminate = function(self, ...)
					G.cam_wanted = {}
					if G.cam_mgr == self then
						G.cam_mgr = nil
					end
					return orig_term(self, ...)
				end
			end

			CameraManager.update = function(self, ...)
				G.cam_mgr = self
				local r1, r2, r3 = orig_cam_update(self, ...)
				if opt("no_scatter") and self.scatter_system and self.observer_id and rawget(_G, "ScatterSystem") then
					pcall(ScatterSystem.move_observer, self.scatter_system, self.observer_id, Vector3(0, 0, -10000))
				end
				return r1, r2, r3
			end
			G.hooked.camera = true
		end

		-- 4. SurfaceEffectManager：焦痕/弹坑、弹孔/脚印、爆炸表面粒子、命中溅射与移动扬尘
		if not G.hooked.surface and rawget(_G, "SurfaceEffectManager") and type(SurfaceEffectManager.do_decal) == "function" then
			local orig_decal = SurfaceEffectManager.do_decal
			SurfaceEffectManager.do_decal = function(self, unit, effect_type, ...)
				if SCORCH_TYPES[effect_type] then
					if opt("no_scorches") then
						return
					end
				elseif opt("no_decals") then
					return
				end
				return orig_decal(self, unit, effect_type, ...)
			end

			if type(SurfaceEffectManager.do_pfx) == "function" then
				local orig_pfx = SurfaceEffectManager.do_pfx
				SurfaceEffectManager.do_pfx = function(self, unit, effect_type, ...)
					if SCORCH_TYPES[effect_type] then
						if opt("no_explosion_fx") then
							return nil
						end
					elseif HIT_FX_TYPES[effect_type] then
						if opt("no_hit_fx") then
							return nil
						end
					end
					return orig_pfx(self, unit, effect_type, ...)
				end
			end
			G.hooked.surface = true
		end

		-- 5. ExplosionManager.do_explosion：仅跳过爆炸视觉粒子，伤害判定、冲击波与音效 100% 保留
		if not G.hooked.explosion and rawget(_G, "ExplosionManager") and type(ExplosionManager.do_explosion) == "function" then
			local orig_expl = ExplosionManager.do_explosion
			ExplosionManager.do_explosion = function(self, ignore_unit, pos, info, ...)
				if opt("no_explosion_fx") and type(info) == "table" and info.effect ~= nil then
					local saved = info.effect
					info.effect = nil
					local ok, r1, r2, r3 = pcall(orig_expl, self, ignore_unit, pos, info, ...)
					info.effect = saved
					if not ok then
						error(r1)
					end
					return r1, r2, r3
				end
				return orig_expl(self, ignore_unit, pos, info, ...)
			end
			G.hooked.explosion = true
		end

		-- 6. EffectManager.spawn_tracer：关闭跳弹火花（保留主弹道线，不影响队友射界判断）
		if not G.hooked.tracer and rawget(_G, "EffectManager") and type(EffectManager.spawn_tracer) == "function" then
			local orig_tracer = EffectManager.spawn_tracer
			EffectManager.spawn_tracer = function(self, ...)
				local r1, r2 = orig_tracer(self, ...)
				if opt("no_hit_fx") and type(self.tracers) == "table" then
					local last = self.tracers[#self.tracers]
					if type(last) == "table" then
						last.bounce_effect = nil
					end
				end
				return r1, r2
			end
			G.hooked.tracer = true
		end
	end

	-- 挂在 WorldManager.update 做定时热加载与延迟挂钩
	if not G.hooked.world and rawget(_G, "WorldManager") and type(WorldManager.update) == "function" then
		local orig_wm_update = WorldManager.update
		G._poll_t = 0
		-- 每帧一次（原版 WorldManager:update(dt) 只传 dt，定参多留两个占位）
		WorldManager.update = function(self, dt, a1, a2)
			G._poll_t = (G._poll_t or 0) + (type(dt) == "number" and dt or 0.016)
			-- 读盘错峰：这一帧 IO 名额被别的模块占了就下一帧再读（HellBoxFrame.io_claim，hellbox_alive.lua）
			local F = rawget(_G, "HellBoxFrame")
			if G._poll_t >= POLL_INTERVAL and (not (type(F) == "table" and type(F.io_claim) == "function") or F.io_claim()) then
				G._poll_t = 0
				pcall(ensure_hooks)
				pcall(poll_config)
				pcall(sync_render_settings)
			end
			return orig_wm_update(self, dt, a1, a2)
		end
		G.hooked.world = true
	end

	pcall(ensure_hooks)
	pcall(poll_config)
	pcall(sync_render_settings)
end
