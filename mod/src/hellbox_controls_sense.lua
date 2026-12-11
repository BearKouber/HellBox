-- HellBox 控件游戏侧感官与赏金雷达 K29（hellbox_controls_sense.lua，2026-12-05 批次 7）
-- 共用全局 HellBoxControls 表：
-- - E199 镜头追随惯性与醉酒摇晃（k29_cam_interp/drunk_amp，独立追踪 offset_dirty，单独关摇晃立即归零，关掉/退局还原 0.60 与零偏移）；
-- - E200 屏幕震动幅度倍率（k29_shake_mult/scope，挂 CameraManager.add_shake，深克隆 amplitude={x,y} 绝不污染原表，反向名表区分枪械微震，尊重 HellBoxHop/HellBoxPerf 防晕开关）；
-- - E201 周期眨眼黑屏干扰（k29_blink_sec/dur/style，经真实 state.hud:register_plugin 渲染 Gui.rect z=60 不盖暂停菜单，暂停/退局归零）；
-- - E202 故障雷达（k29_radar_jam_on，房主清 PatrolManager.send_patrol_info + 挂 PatrolManager.get_patrol_hud_info + 原版 6 参数 Hud.draw_map 清第 4 参数 hud_info.patrols_info）；
-- - E203 低血量屏幕暗角（k29_lowhp_alpha/style，clamp(hp/max_hp,0,1) 防倒地负血算爆，观战淡出，经 HUD 插件自动绘制）；
-- - E204 随机赏金敌军标记与全队击杀奖励（k29_bounty_on/sec/heal/ammo_on/cd，HUD 插件 world_to_viewport 头顶标含 depth>0 防背面倒影，despawn 清标不白发奖，击杀全队回血 + 远端 rpc_give_ammunition 补弹 + 减 CD）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

		-- ============================================================ 运行期状态（跨局 reset_sense 清空，踩坑 #20）
		C._k29_cam_dirty = C._k29_cam_dirty or false
		C._k29_offset_dirty = C._k29_offset_dirty or false
		C._k29_cam_ref = C._k29_cam_ref or nil
		C._k29_hud_ref = C._k29_hud_ref or nil
		C._k29_hud_id = C._k29_hud_id or nil
		C._k29_blink_next = C._k29_blink_next or nil
		C._k29_blink_start = C._k29_blink_start or nil
		C._k29_blink_alpha = C._k29_blink_alpha or 0
		C._k29_lowhp_cur_alpha = C._k29_lowhp_cur_alpha or 0
		C._k29_bounty_unit = C._k29_bounty_unit or nil
		C._k29_bounty_next = C._k29_bounty_next or nil
		C._k29_bounty_banner_until = C._k29_bounty_banner_until or 0
		C._k29_shake_name_by_tbl = C._k29_shake_name_by_tbl or {}

		C.K29_GUNFIRE_PATTERNS = {
			"assaultrifle", "rifle", "machinegun", "shotgun", "railgun",
			"smg", "submachine", "pistol", "revolver", "laser", "melee",
			"carbine", "sniper", "flamethrower", "burst",
		}

		C._sense_color = function(a, r, g, b)
			local cf = rawget(_G, "Color")
			if type(cf) == "function" then
				local ok, col = pcall(cf, a, r, g, b)
				if ok and col ~= nil then return col end
			end
			return { a, r, g, b }
		end

		C._sense_vec3 = function(x, y, z)
			local V3 = rawget(_G, "Vector3")
			local callable = (type(V3) == "function")
				or (type(V3) == "table" and getmetatable(V3) ~= nil and type(getmetatable(V3).__call) == "function")
			if callable then
				local ok, v = pcall(V3, x or 0, y or 0, z or 0)
				if ok and v ~= nil then return v end
			end
			return { x or 0, y or 0, z or 0, x = x or 0, y = y or 0, z = z or 0 }
		end

		C._sense_vec2 = function(x, y)
			local V2 = rawget(_G, "Vector2")
			local callable = (type(V2) == "function")
				or (type(V2) == "table" and getmetatable(V2) ~= nil and type(getmetatable(V2).__call) == "function")
			if callable then
				local ok, v = pcall(V2, x or 0, y or 0)
				if ok and v ~= nil then return v end
			end
			return { x or 0, y or 0, x = x or 0, y = y or 0 }
		end

		C._sense_no_shake_active = function()
			if rawget(_G, "HellBoxNoShakeActive") == true then return true end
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

		C._sense_refresh_shake_names = function()
			local css = rawget(_G, "CameraShakeSettings")
			if type(css) ~= "table" then return end
			for name, tbl in pairs(css) do
				if type(tbl) == "table" and type(name) == "string" then
					C._k29_shake_name_by_tbl[tbl] = string.lower(name)
				end
			end
		end

		C._sense_is_gunfire_shake = function(shake_settings)
			if type(shake_settings) ~= "table" then return false end
			if shake_settings.is_gunfire == true then return true end
			if shake_settings.is_explosion == true then return false end
			local sname = C._k29_shake_name_by_tbl[shake_settings]
			if sname == nil then
				C._sense_refresh_shake_names()
				sname = C._k29_shake_name_by_tbl[shake_settings]
			end
			if type(sname) == "string" then
				for i = 1, #C.K29_GUNFIRE_PATTERNS do
					if string.find(sname, C.K29_GUNFIRE_PATTERNS[i], 1, true) then
						return true
					end
				end
				return false
			end
			-- 兜底：未知匿名表按振幅阈值判断小幅微震
			local amp = shake_settings.amplitude
			local max_a = 0
			if type(amp) == "table" then
				max_a = math.max(math.abs(tonumber(amp.x) or 0), math.abs(tonumber(amp.y) or 0))
			elseif type(amp) == "number" then
				max_a = math.abs(amp)
			end
			return max_a > 0 and max_a < 0.04
		end

		-- ============================================================ E199：镜头追随惯性与醉酒摇晃
		C.step_k29_camera = function(state)
			local interp = C.num("k29_cam_interp", 0.60, 0.25, 1.00)
			local amp = C.num("k29_drunk_amp", 0.0, 0.0, 1.5)
			local active = (math.abs(interp - 0.60) > 1e-4) or (amp > 1e-4)
			local cm = (type(state) == "table" and state.camera_manager) or rawget(_G, "CameraManager")
			if type(cm) ~= "table" then return end
			C._k29_cam_ref = cm
			if not active then
				if C._k29_cam_dirty or C._k29_offset_dirty then
					if type(cm.set_follow_position_interp) == "function" then pcall(cm.set_follow_position_interp, cm, 0.60) end
					if type(cm.set_offset) == "function" then pcall(cm.set_offset, cm, C._sense_vec3(0, 0, 0)) end
					C._k29_cam_dirty = false
					C._k29_offset_dirty = false
				end
				return
			end
			C._k29_cam_dirty = true
			if type(cm.set_follow_position_interp) == "function" then
				pcall(cm.set_follow_position_interp, cm, interp)
			end
			if amp > 1e-4 then
				if type(cm.set_offset) == "function" then
					local t = C.now_sec()
					local ox = math.sin(t * 1.15) * amp
					local oy = math.cos(t * 0.87) * amp
					pcall(cm.set_offset, cm, C._sense_vec3(ox, oy, 0))
					C._k29_offset_dirty = true
				end
			elseif C._k29_offset_dirty then
				if type(cm.set_offset) == "function" then
					pcall(cm.set_offset, cm, C._sense_vec3(0, 0, 0))
				end
				C._k29_offset_dirty = false
			end
		end

		-- ============================================================ E200：屏幕震动幅度倍率（深克隆 amplitude 子表不污染原表）
		C._wrap_k29_camera_shake = function(cm_cls)
			if type(cm_cls) ~= "table" then return false end
			if rawget(cm_cls, "_hb_ctl_k29_shake") then return true end
			C._sense_refresh_shake_names()
			local hooked = false
			for _, mname in ipairs({ "add_shake", "shake" }) do
				if type(cm_cls[mname]) == "function" then
					local orig = cm_cls[mname]
					cm_cls[mname] = function(self, shake_settings, ...)
						-- 尊重真实「关闭画面震动」防晕开关
						if C._sense_no_shake_active() then
							return orig(self, shake_settings, ...)
						end
						local mult = C.num("k29_shake_mult", 1.0, 0.0, 4.0)
						if math.abs(mult - 1.0) <= 1e-4 or type(shake_settings) ~= "table" then
							return orig(self, shake_settings, ...)
						end
						local scope = tostring(C.p("k29_shake_scope", "explosions"))
						if scope == "explosions" and C._sense_is_gunfire_shake(shake_settings) then
							return orig(self, shake_settings, ...)
						end
						-- 浅拷贝外层并深克隆 amplitude={x,y} 子表，绝不污染原版共享 CameraShakeSettings（踩坑 #4/#21）
						local clone = {}
						for k, v in pairs(shake_settings) do clone[k] = v end
						local amp = shake_settings.amplitude
						if type(amp) == "table" then
							local ac = {}
							for ak, av in pairs(amp) do
								if type(av) == "number" then
									ac[ak] = av * mult
								else
									ac[ak] = av
								end
							end
							clone.amplitude = ac
						elseif type(amp) == "number" then
							clone.amplitude = amp * mult
						end
						return orig(self, clone, ...)
					end
					hooked = true
				end
			end
			if hooked then
				cm_cls._hb_ctl_k29_shake = true
				C.log("装上了：CameraManager.add_shake (k29_shake_mult)", "INFO")
			end
			return hooked
		end

		-- ============================================================ E201 周期眨眼黑屏 & E203 低血暗角 & E204 赏金头顶标（渲染与计算）
		C.step_k29_visuals = function(state, dt)
			local now = C.now_sec()
			-- E201 眨眼黑屏
			local b_sec = math.floor(C.num("k29_blink_sec", 0, 0, 60) + 0.5)
			if b_sec > 0 and not (type(state) == "table" and state.is_paused == true) then
				local dur = C.num("k29_blink_dur", 1.8, 0.5, 4.0)
				if C._k29_blink_next == nil then C._k29_blink_next = now + b_sec end
				if C._k29_blink_start == nil and now >= C._k29_blink_next then
					C._k29_blink_start = now
					C._k29_blink_next = now + b_sec
				end
				if C._k29_blink_start ~= nil then
					local el = now - C._k29_blink_start
					if el >= dur then
						C._k29_blink_start = nil
						C._k29_blink_alpha = 0
					else
						local half = dur * 0.5
						local frac = (el < half) and (el / math.max(0.15, half * 0.45)) or ((dur - el) / math.max(0.15, half * 0.45))
						C._k29_blink_alpha = math.max(0, math.min(1, frac))
					end
				else
					C._k29_blink_alpha = 0
				end
			else
				C._k29_blink_start = nil
				C._k29_blink_next = nil
				C._k29_blink_alpha = 0
			end

			-- E203 低血量屏幕暗角（严格 clamp(hp/max_hp, 0, 1) 防倒地负血算爆，观战淡出）
			local max_a = C.num("k29_lowhp_alpha", 0.0, 0.0, 0.9)
			if max_a <= 1e-4 then
				C._k29_lowhp_cur_alpha = 0
				return
			end
			local hp_frac = 1.0
			local found_local = false
			local avs = C.all_alive_avatars(state)
			for i = 1, #avs do
				local u = avs[i]
				local m_hs = C.health_master_state(state, u)
				if type(m_hs) == "table" and m_hs.is_dead ~= true then
					local max_hp = tonumber(m_hs.max_hitpoints) or 100
					local cur_hp = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints) or max_hp
					if max_hp > 0 then
						local f = cur_hp / max_hp
						if f < 0 then f = 0 elseif f > 1 then f = 1 end
						if f < hp_frac then hp_frac = f end
						found_local = true
					end
				end
			end
			if not found_local then
				C._k29_lowhp_cur_alpha = 0
			else
				C._k29_lowhp_cur_alpha = max_a * (1.0 - hp_frac)
			end
		end

		-- 在 HUD 渲染期间画眨眼与低血暗角（z=60 不遮挡暂停菜单）
		C.draw_k29_overlays = function(gui, w, h)
			local G = rawget(_G, "Gui")
			if gui == nil or type(G) ~= "table" or type(G.rect) ~= "function" then return end
			if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then return end
			-- 1) E203 低血暗角四边
			local la = C._k29_lowhp_cur_alpha or 0
			if la > 0.01 then
				local style = tostring(C.p("k29_lowhp_style", "red"))
				local r, g, b = (style == "red") and 140 or 10, (style == "red") and 12 or 10, (style == "red") and 12 or 10
				local col = C._sense_color(math.floor(la * 255), r, g, b)
				local bw = math.floor(w * 0.08)
				local bh = math.floor(h * 0.10)
				pcall(G.rect, gui, C._sense_vec3(0, 0, 55), C._sense_vec2(w, bh), col)
				pcall(G.rect, gui, C._sense_vec3(0, h - bh, 55), C._sense_vec2(w, bh), col)
				pcall(G.rect, gui, C._sense_vec3(0, bh, 55), C._sense_vec2(bw, h - bh * 2), col)
				pcall(G.rect, gui, C._sense_vec3(w - bw, bh, 55), C._sense_vec2(bw, h - bh * 2), col)
			end
			-- 2) E201 周期眨眼黑屏
			local ba = C._k29_blink_alpha or 0
			if ba > 0.01 then
				local bstyle = tostring(C.p("k29_blink_style", "eyelids"))
				if bstyle == "eyelids" then
					local lid_h = math.floor((h * 0.52) * ba)
					local col = C._sense_color(245, 0, 0, 0)
					pcall(G.rect, gui, C._sense_vec3(0, 0, 60), C._sense_vec2(w, lid_h), col)
					pcall(G.rect, gui, C._sense_vec3(0, h - lid_h, 60), C._sense_vec2(w, lid_h), col)
				else
					local col = C._sense_color(math.floor(ba * 245), 0, 0, 0)
					pcall(G.rect, gui, C._sense_vec3(0, 0, 60), C._sense_vec2(w, h), col)
				end
			end
		end

		-- E204 赏金目标头顶 3D->2D 定位标（严格校验 depth > 0 防镜头背面倒影）
		C.draw_k29_bounty_marker = function(state, hd_gui, w, h)
			if not C.on("k29_bounty_on", false) then return end
			local bu = C._k29_bounty_unit
			if bu == nil or not C.unit_alive(bu) then return end
			if type(C.is_unit_dead) == "function" and C.is_unit_dead(state, bu) then return end
			local U = rawget(_G, "Unit")
			if type(U) ~= "table" or type(U.world_position) ~= "function" then return end
			local ok_p, upos = pcall(U.world_position, bu, 0)
			if not (ok_p and upos ~= nil) then return end
			local ux, uy, uz = 0, 0, 0
			local V3 = rawget(_G, "Vector3")
			if type(V3) == "table" and type(V3.to_elements) == "function" then
				local ok_e, x, y, z = pcall(V3.to_elements, upos)
				if ok_e and type(x) == "number" then ux, uy, uz = x, y, z or 0 end
			elseif type(upos) == "table" then
				ux = tonumber(upos.x) or tonumber(upos[1]) or 0
				uy = tonumber(upos.y) or tonumber(upos[2]) or 0
				uz = tonumber(upos.z) or tonumber(upos[3]) or 0
			end
			local cm = (type(state) == "table" and state.camera_manager) or rawget(_G, "CameraManager")
			local ok_v, spos = false, nil
			local target_pos = C._sense_vec3(ux, uy, uz + 2.2)
			if type(cm) == "table" then
				local vp = cm.viewport
				if type(vp) == "table" and type(vp.world_to_viewport) == "function" then
					ok_v, spos = pcall(vp.world_to_viewport, vp, target_pos)
				elseif type(cm.world_to_viewport) == "function" then
					ok_v, spos = pcall(cm.world_to_viewport, cm, target_pos)
				end
			end
			if not (ok_v and spos ~= nil) then return end
			local sx, sy, depth = 0, 0, 0
			if type(V3) == "table" and type(V3.to_elements) == "function" then
				local ok_s, x, y, z = pcall(V3.to_elements, spos)
				if ok_s and type(x) == "number" then sx, sy, depth = x, y, z or 0 end
			elseif type(spos) == "table" then
				sx = tonumber(spos.x) or tonumber(spos[1]) or 0
				sy = tonumber(spos.y) or tonumber(spos[2]) or 0
				depth = tonumber(spos.z) or tonumber(spos[3]) or 0
			end
			-- 镜头背面深度 <= 0 或 NaN/Inf 绝不绘制倒影标！
			if sx ~= sx or sy ~= sy or depth ~= depth or depth <= 0 or depth == math.huge then return end
			if sx < -40 or sx > w + 40 or sy < -40 or sy > h + 40 then return end

			local gold = C._sense_color(255, 255, 215, 50)
			local dark = C._sense_color(200, 30, 20, 5)
			local gui = type(hd_gui) == "table" and hd_gui.gui or nil
			local G = rawget(_G, "Gui")
			if gui ~= nil and type(G) == "table" and type(G.rect) == "function" then
				pcall(G.rect, gui, C._sense_vec3(sx - 10, sy - 10, 50), C._sense_vec2(20, 20), dark)
				pcall(G.rect, gui, C._sense_vec3(sx - 7, sy - 7, 51), C._sense_vec2(14, 14), gold)
			end
			if type(hd_gui) == "table" and type(hd_gui.text) == "function" then
				pcall(hd_gui.text, hd_gui, "[赏金]", C._sense_vec3(sx - 24, sy + 16, 52), gold)
			end
		end

		C._k29_ensure_hud_plugin = function(state)
			local hud = type(state) == "table" and state.hud or nil
			if type(hud) ~= "table" or type(hud.register_plugin) ~= "function" then return end
			if C._k29_hud_ref == hud and C._k29_hud_id ~= nil then return end
			if C._k29_hud_id ~= nil and C._k29_hud_ref ~= nil and type(C._k29_hud_ref.unregister_plugin) == "function" then
				pcall(C._k29_hud_ref.unregister_plugin, C._k29_hud_ref, C._k29_hud_id)
			end
			C._k29_hud_id, C._k29_hud_ref = nil, nil
			C._k29_draw_hud_body = function(hd_gui, fallback_st)
				if not C.has_active_params() then return end
				local cur_st = C.current_game_state() or fallback_st
				if type(cur_st) == "table" and cur_st.is_paused == true then return end
				local w, h = 1920, 1080
				local app = rawget(_G, "Application")
				if type(app) == "table" and type(app.resolution) == "function" then
					local ok_r, rw, rh = pcall(app.resolution)
					if ok_r and type(rw) == "number" and type(rh) == "number" and rw > 0 and rh > 0 then
						w, h = rw, rh
					end
				end
				local gui = type(hd_gui) == "table" and hd_gui.gui or nil
				if gui ~= nil then
					C.draw_k29_overlays(gui, w, h)
				end
				C.draw_k29_bounty_marker(cur_st, hd_gui, w, h)
			end
			local ok_reg, hid = pcall(hud.register_plugin, hud, function(hd_gui, _hdt)
				pcall(C._k29_draw_hud_body, hd_gui, state)
			end)
			if ok_reg and hid ~= nil then
				C._k29_hud_id = hid
				C._k29_hud_ref = hud
			end
		end

		-- ============================================================ E202：故障雷达（房主同步 + 本地双管齐下）
		C._wrap_k29_radar_host = function(pm)
			if type(pm) ~= "table" then return false end
			if rawget(pm, "_hb_ctl_k29_radar") then return true end
			local hooked = false
			if type(pm.send_patrol_info) == "function" then
				local orig_sp = pm.send_patrol_info
				pm.send_patrol_info = function(self, ...)
					if C.on("k29_radar_jam_on", false) then
						local saved = self.patrols
						self.patrols = {}
						local ok, r1, r2, r3 = pcall(orig_sp, self, ...)
						self.patrols = saved
						if not ok then error(r1, 0) end
						return r1, r2, r3
					end
					return orig_sp(self, ...)
				end
				hooked = true
			end
			-- 扫描刷新周期会调 get_patrol_hud_info 重填红点，同时屏蔽以杜绝漏红点与提示音
			if type(pm.get_patrol_hud_info) == "function" then
				local orig_gh = pm.get_patrol_hud_info
				pm.get_patrol_hud_info = function(self, ...)
					if C.on("k29_radar_jam_on", false) then
						return {}
					end
					return orig_gh(self, ...)
				end
				hooked = true
			end
			if hooked then
				pm._hb_ctl_k29_radar = true
				C.log("装上了：PatrolManager.send_patrol_info/get_patrol_hud_info (k29_radar_jam)", "INFO")
			end
			return hooked
		end

		-- 原版真实 6 参数签名：Hud.draw_map(self, dt, avatar_unit, hud_info, hd_gui, player_idx)
		C._wrap_k29_hud_map = function(hud)
			if type(hud) ~= "table" or type(hud.draw_map) ~= "function" then return false end
			if rawget(hud, "_hb_ctl_k29_radar_hud") then return true end
			local orig_dm = hud.draw_map
			hud.draw_map = function(self, dt, avatar_unit, hud_info, a4, a5)
				if C.on("k29_radar_jam_on", false) and type(hud_info) == "table" and hud_info.patrols_info ~= nil then
					local saved = hud_info.patrols_info
					hud_info.patrols_info = {}
					local ok, r1, r2, r3 = pcall(orig_dm, self, dt, avatar_unit, hud_info, a4, a5)
					hud_info.patrols_info = saved
					if not ok then error(r1, 0) end
					return r1, r2, r3
				end
				return orig_dm(self, dt, avatar_unit, hud_info, a4, a5)
			end
			hud._hb_ctl_k29_radar_hud = true
			C.log("装上了：Hud.draw_map (k29_radar_jam)", "INFO")
			return true
		end

		-- ============================================================ E204：随机赏金敌军标记与全队击杀奖励
		C._k29_reduce_local_cd = function(state, cd_red)
			if cd_red <= 0 then return end
			local em = type(state) == "table" and state.entity_manager or nil
			if type(em) ~= "table" or type(em.get_master_entities) ~= "function" then return end
			local ok_i, invs = pcall(em.get_master_entities, em, "inventory")
			if not (ok_i and type(invs) == "table") then return end
			for _, ctx in pairs(invs) do
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) == "table" and type(st.stratagems) == "table" then
					for _, slot in ipairs(st.stratagems) do
						if type(slot) == "table" and type(slot.cooldown_timer) == "number" and slot.cooldown_timer > 0 then
							slot.cooldown_timer = math.max(0, slot.cooldown_timer - cd_red)
						end
					end
				end
			end
		end

		C._k29_grant_bounty_rewards = function(state)
			if type(state) ~= "table" then return end
			local now = C.now_sec()
			C._k29_bounty_banner_until = now + 4.0
			-- 本地战备减 CD（房主与装 Mod 客机各自扣减本机 inventory Master）
			local cd_red = math.floor(C.num("k29_bounty_cd", 8, 0, 20) + 0.5)
			C._k29_reduce_local_cd(state, cd_red)

			if state.is_server ~= true then return end
			local avs = C.all_alive_avatars(state)
			-- 1) 全队回血（含远端 rpc_set_hitpoints_request）
			local heal_pct = math.floor(C.num("k29_bounty_heal", 30, 0, 100) + 0.5)
			if heal_pct > 0 and type(C._squad_heal_pct_any) == "function" then
				for i = 1, #avs do
					C._squad_heal_pct_any(state, avs[i], heal_pct)
				end
			end
			-- 2) 全队补弹（本机 Master 走 EntityAux.queue_command_master 传入合法 pickup_unit=u 防 AmmoBackpackComponent Unit.name_hash(nil) 崩溃；远端客机发原版合法 rpc_give_ammunition）
			if C.on("k29_bounty_ammo_on", true) then
				local ea = rawget(_G, "EntityAux")
				local em = state.entity_manager
				if type(em) == "table" and type(em.get_master_entities) == "function"
					and type(ea) == "table" and type(ea.queue_command_master) == "function" then
					local ok_i, invs = pcall(em.get_master_entities, em, "inventory")
					if ok_i and type(invs) == "table" then
						for u in pairs(invs) do
							if C.unit_alive(u) then
								pcall(ea.queue_command_master, u, "inventory", "ammo_pickup", u)
							end
						end
					end
				end
				local nr = state.network_router
				if type(nr) == "table" and type(nr.transmit_to) == "function" then
					for i = 1, #avs do
						local av = avs[i]
						if C.unit_alive(av) then
							local is_local = (type(ea) == "table" and type(ea.owned) == "function" and select(2, pcall(ea.owned, av)) == true)
								or (C.health_master_state(state, av) ~= nil)
							if not is_local then
								local peer = (type(ea) == "table" and type(ea.owner) == "function" and select(2, pcall(ea.owner, av))) or nil
								if peer ~= nil then
									pcall(nr.transmit_to, nr, peer, "rpc_give_ammunition", av, av)
								end
							end
						end
					end
				end
			end
		end

		C.step_k29_bounty = function(state)
			if not C.on("k29_bounty_on", false) then
				C._k29_bounty_unit = nil
				C._k29_bounty_next = nil
				return
			end
			if type(state) ~= "table" or state.is_server ~= true then return end
			local now = C.now_sec()
			if C._k29_bounty_unit ~= nil then
				-- 若实体已死且处于尸体留存态（未 despawn），兜底触发一次奖励并清标
				if C.unit_alive(C._k29_bounty_unit) and type(C.is_unit_dead) == "function" and C.is_unit_dead(state, C._k29_bounty_unit) then
					C._k29_bounty_unit = nil
					C._k29_bounty_next = now + math.floor(C.num("k29_bounty_sec", 15, 10, 45) + 0.5)
					C._k29_grant_bounty_rewards(state)
				elseif not C.unit_alive(C._k29_bounty_unit) then
					-- 赏金怪脱战 despawn 时清标重选，绝不白发奖（踩坑 #20）
					C._k29_bounty_unit = nil
					C._k29_bounty_next = now + math.floor(C.num("k29_bounty_sec", 15, 10, 45) + 0.5)
				end
			end
			if C._k29_bounty_unit ~= nil then return end
			if C._k29_bounty_next ~= nil and now < C._k29_bounty_next then return end
			local em = state.entity_manager
			if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then return end
			local ok_e, enemies = pcall(em.get_slave_entities, em, "enemy")
			if not ok_e or type(enemies) ~= "table" then return end
			local cands = {}
			for eu in pairs(enemies) do
				if C.unit_alive(eu) and not (type(C.is_unit_dead) == "function" and C.is_unit_dead(state, eu)) then
					cands[#cands + 1] = eu
				end
			end
			if #cands > 0 then
				C._k29_bounty_unit = cands[math.random(1, #cands)]
				C._k29_bounty_next = nil
			end
		end

		if type(C.on_enemy_dead) == "function" then
			C.on_enemy_dead("k29_bounty_kill", function(state, unit)
				if not C.on("k29_bounty_on", false) or unit == nil then return end
				if C._k29_bounty_unit ~= nil and unit == C._k29_bounty_unit then
					C._k29_bounty_unit = nil
					C._k29_bounty_next = C.now_sec() + math.floor(C.num("k29_bounty_sec", 15, 10, 45) + 0.5)
					C._k29_grant_bounty_rewards(state)
				end
			end)
		end

		-- ============================================================ HUD 提示（赏金目标 / 故障雷达）
		bus.hud_add("k29_sense", 180, function(state, now)
			local lines = {}
			if C.on("k29_radar_jam_on", false) then
				lines[#lines + 1] = { "雷达故障：敌军红点离线", C._sense_color(255, 255, 130, 90) }
			end
			if (C._k29_bounty_banner_until or 0) > now then
				lines[#lines + 1] = { "赏金目标已击杀！全队获得补给奖励", C._sense_color(255, 120, 255, 150) }
			elseif C._k29_bounty_unit ~= nil and C.unit_alive(C._k29_bounty_unit) then
				lines[#lines + 1] = { "赏金目标已标记：集火击杀领奖！", C._sense_color(255, 255, 215, 70) }
			end
			return #lines > 0 and lines or nil
		end)

		-- ============================================================ 生命周期：幂等补装 & 跨局清理
		C.install_sense_hooks = function()
			C._wrap_k29_camera_shake(rawget(_G, "CameraManager"))
			C._wrap_k29_radar_host(rawget(_G, "PatrolManager"))
			C._wrap_k29_hud_map(rawget(_G, "Hud"))
		end

		C.reset_sense = function()
			local state = C.current_game_state()
			if C._k29_cam_dirty or C._k29_offset_dirty then
				local cm = (type(state) == "table" and state.camera_manager) or C._k29_cam_ref or rawget(_G, "CameraManager")
				if type(cm) == "table" then
					if type(cm.set_follow_position_interp) == "function" then pcall(cm.set_follow_position_interp, cm, 0.60) end
					if type(cm.set_offset) == "function" then pcall(cm.set_offset, cm, C._sense_vec3(0, 0, 0)) end
				end
			end
			if C._k29_hud_id ~= nil and C._k29_hud_ref ~= nil and type(C._k29_hud_ref.unregister_plugin) == "function" then
				pcall(C._k29_hud_ref.unregister_plugin, C._k29_hud_ref, C._k29_hud_id)
			end
			C._k29_hud_id = nil
			C._k29_hud_ref = nil
			C._k29_cam_dirty = false
			C._k29_offset_dirty = false
			C._k29_cam_ref = nil
			C._k29_blink_next = nil
			C._k29_blink_start = nil
			C._k29_blink_alpha = 0
			C._k29_lowhp_cur_alpha = 0
			C._k29_bounty_unit = nil
			C._k29_bounty_next = nil
			C._k29_bounty_banner_until = 0
		end

		C.tick_sense = function(state, dt)
			if not C._hooks_due or C._hooks_due("sense", dt) then
				C.install_sense_hooks()
			end
			if C._idle_skip and C._idle_skip("sense") then return end
			if type(state) ~= "table" or state.generated_level == nil then return end
			C._k29_ensure_hud_plugin(state)
			C.step_k29_camera(state)
			C.step_k29_visuals(state, dt)
			C.step_k29_bounty(state)
		end

		bus.on_tick("controls_sense", C.tick_sense)
		bus.on_reset("controls_sense", C.reset_sense)
	end
end
