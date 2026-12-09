-- [hellbox music] 游戏音乐状态回报（独存《雨爱》 + 机动车车载音乐）
-- 纯客户端只读观察：每 0.25 秒检查一次当前关卡存活人数与本机载具驾驶状态，
-- 仅在状态变化或每 2 秒心跳时写入 %APPDATA%/Arrowhead/Helldivers/hellbox/music-state.txt，
-- 由 HellBox 主程序实时播放对应音频。不影响任何联机同步或平衡。
-- 注意：本文件拼进 character_state_machine，严禁顶层 return、严禁顶层 local。
do
	local G = rawget(_G, "HellBoxMusicState") or {}
	HellBoxMusicState = G

	local CHECK_INTERVAL = 0.25
	local HEARTBEAT_INTERVAL = 3.0

	local function go_exists(go)
		return go ~= nil and type(go.exists) == "function" and go:exists() == true
	end

	local function go_get_bool(go, key)
		return type(go.has) == "function" and go:has(key) and go:get(key) == true
	end

	local function go_get_val(go, key)
		return type(go.has) == "function" and go:has(key) and go:get(key) or nil
	end

	local function go_owned(go)
		return type(go.owned) == "function" and go:owned() == true
	end

	local function now_sec()
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local t = app.time_since_launch()
			if type(t) == "number" then
				return t
			end
		end
		return os.clock()
	end

	local function state_path()
		local appdata = os.getenv and os.getenv("APPDATA")
		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/music-state.txt")
	end

	local function unit_alive(u)
		if not u then
			return false
		end
		local U = rawget(_G, "Unit")
		if type(U) ~= "table" or type(U.alive) ~= "function" then
			return false
		end
		local ok, res = pcall(U.alive, u)
		return ok and res == true
	end

	local function state_now()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if type(sm) ~= "table" then
			return "boot", nil
		end
		local name, st
		if type(sm.get_current_state_name) == "function" then
			local ok, n = pcall(sm.get_current_state_name, sm)
			name = ok and type(n) == "string" and n or nil
		end
		if name == nil and type(sm.current_state_name) == "string" then
			name = sm.current_state_name
		end
		if type(sm.get_current_state) == "function" then
			local ok, s = pcall(sm.get_current_state, sm)
			st = ok and type(s) == "table" and s or nil
		end
		if st == nil and type(sm.state) == "table" then
			st = sm.state
		end
		return name or "unknown", st
	end

	local function unit_path_of(u)
		if not u or not unit_alive(u) then
			return ""
		end
		local U = rawget(_G, "Unit")
		if type(U) == "table" and type(U.get_data) == "function" then
			local ok, sp = pcall(U.get_data, u, "settings_path")
			if ok and type(sp) == "string" and sp ~= "" then
				return sp
			end
		end
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			local ok, s = pcall(lsm.get_settings_by_unit, lsm, u)
			if ok and type(s) == "table" then
				if type(s.unit_path) == "string" and s.unit_path ~= "" then
					return s.unit_path
				end
				if type(s.settings_path) == "string" and s.settings_path ~= "" then
					return s.settings_path
				end
			end
		end
		return ""
	end

	local function get_comp_state(u, comp)
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" then
			return nil
		end
		if type(ea.has_component_master) == "function" and type(ea.state_master) == "function" then
			local ok_h, has = pcall(ea.has_component_master, u, comp)
			if ok_h and has then
				local ok_s, st = pcall(ea.state_master, u, comp)
				if ok_s and type(st) == "table" then
					return st
				end
			end
		end
		if type(ea.has_component) == "function" and type(ea.state) == "function" then
			local ok_h, has = pcall(ea.has_component, u, comp)
			if ok_h and has then
				local ok_s, st = pcall(ea.state, u, comp)
				if ok_s and type(st) == "table" then
					return st
				end
			end
		end
		return nil
	end

	local function classify_vehicle(vunit)
		local vp = string.lower(unit_path_of(vunit))
		local vst = get_comp_state(vunit, "vehicle")
		local vi = type(vst) == "table" and vst.vehicle_info or nil
		local vtype = type(vi) == "table" and type(vi.vehicle_type) == "string" and string.lower(vi.vehicle_type) or ""

		if vtype == "exosuit" or vp:find("mechsuit", 1, true) or vp:find("exosuit", 1, true) then
			return "exo", "exo"
		end
		if vp:find("infantryvehicle_cannon", 1, true) then
			return "motor", "hav"
		end
		if vp:find("infantryvehicle", 1, true) then
			return "motor", "apc"
		end
		if vp:find("tankdestroyer", 1, true) then
			return "motor", "tank"
		end
		if vp:find("bike", 1, true) or vtype == "bike" then
			return "motor", "bike"
		end
		if vtype == "mannable_turret" or vp:find("turret", 1, true) then
			return "turret", "turret"
		end
		if vtype == "apc" or vtype == "tank" or vtype == "car" or vtype == "vehicle" then
			return "motor", vtype
		end
		return "other", vtype ~= "" and vtype or "other"
	end

	local function avatar_state_name(av)
		local cs = get_comp_state(av, "character")
		if type(cs) ~= "table" then
			return "", nil
		end
		local cur = cs.current_state
		local cname = type(cur) == "table" and tostring(cur.name or "") or ""
		return cname, cs
	end

	local function is_avatar_extracting(av)
		if not unit_alive(av) then
			return false
		end
		local cname, cs = avatar_state_name(av)
		if type(cs) == "table" and cs.has_extracted == true then
			return true
		end
		return cname == "CharacterStateExtract"
	end

	local function is_avatar_dead(av)
		if not unit_alive(av) then
			return false
		end
		local hs = get_comp_state(av, "health")
		if type(hs) == "table" and hs.is_dead == true then
			return true
		end
		local cname = avatar_state_name(av)
		return cname == "CharacterStateDead"
	end

	local function is_avatar_alive_on_field(av)
		if not unit_alive(av) then
			return false
		end
		if is_avatar_dead(av) or is_avatar_extracting(av) then
			return false
		end
		local cname = avatar_state_name(av)
		if cname == "CharacterStateCutscene" or cname == "CharacterStateSleep" then
			return false
		end
		return true
	end

	local function is_mission_ended(st)
		if type(st) ~= "table" then
			return false
		end
		if st.abort_mission == true or st.game_state == "game_over" or st.wants_exit == true then
			return true
		end
		local mm = st.mission_manager
		if type(mm) == "table" then
			if mm.extraction_done == true or mm.mission_completed == true then
				return true
			end
		end
		return false
	end

	local function has_active_reinforce(st, players)
		if type(st) ~= "table" then
			return false
		end
		-- 1) 场上存在已落地激活（非飞行中、非掉坑、非禁投区中止）的增援信标
		local em = st.entity_manager
		if type(em) == "table" and type(em.get_slave_entities) == "function" then
			local ok_se, strat_ents = pcall(em.get_slave_entities, em, "stratagem")
			local ls = rawget(_G, "LoadoutSettings")
			local strats = type(ls) == "table" and ls.stratagems or nil
			if ok_se and type(strat_ents) == "table" and type(strats) == "table" then
				for _, ent in pairs(strat_ents) do
					local s = type(ent) == "table" and ent.state or nil
					if type(s) == "table" and s.has_been_enabled == true and s.abort ~= true and s.stratagem_id ~= nil then
						local info = strats[s.stratagem_id]
						if type(info) == "table" and info.name == "stratagem_reinforce" then
							return true
						end
					end
				end
			end
		end
		-- 2) 已有队友进入空投仓复活下落流程
		if (tonumber(st.num_respawning_players) or 0) > 0 then
			return true
		end
		local mm = st.mission_manager
		if type(mm) == "table" and (tonumber(mm.num_respawning_players) or 0) > 0 then
			return true
		end
		for _, p in pairs(players) do
			if type(p) == "table" then
				if p.is_respawning == true or (tonumber(p.spawn_timer) or 0) > 0 then
					return true
				end
			end
		end
		return false
	end

	local function write_state(payload)
		local p = state_path()
		if not p then
			return
		end
		local f = io.open(p, "wb")
		if not f then
			return
		end
		f:write(payload)
		f:close()
	end

	local function format_idle(state_name)
		return table.concat({
			"HBMUSIC1",
			"ts=" .. tostring(os.time()),
			"state=" .. tostring(state_name or "idle"),
			"in_game=0",
			"total=0",
			"alive=0",
			"dead=0",
			"local_alive=0",
			"extracted=0",
			"mission_ended=0",
			"reinforce_active=0",
			"max_alive=0",
			"elapsed=0",
			"driving_motor=0",
			"seated_motor=0",
			"driving_exo=0",
			"vehicle=none",
		}, "\n") .. "\n"
	end

	local function flush_idle(state_name)
		G._session_gl = nil
		G._mission_start = nil
		G._max_alive = 0
		G._ever_alive = {}
		G._last_sig = "idle:" .. tostring(state_name or "idle")
		G._last_write = now_sec()
		pcall(write_state, format_idle(state_name))
	end

	local function ensure_exit_hooks()
		if not G._sg_hooked then
			local sg = rawget(_G, "StateGame")
			if type(sg) == "table" and type(sg.on_exit) == "function" then
				if not rawget(sg, "_hb_music_exit") then
					local orig_exit = sg.on_exit
					sg.on_exit = function(self, ...)
						flush_idle("exit_game")
						return orig_exit(self, ...)
					end
					sg._hb_music_exit = true
				end
				G._sg_hooked = true
			end
		end
	end

	local function collect_and_write()
		ensure_exit_hooks()
		-- HellBox 未开启时不写盘，减少无用 I/O
		local hba = rawget(_G, "HellBoxAlive")
		if type(hba) == "table" and type(hba.live_off) == "function" then
			local ok_l, is_off = pcall(hba.live_off)
			if ok_l and is_off == true then
				return
			end
		end

		-- 2026-12-10 性能：桌面端「音乐」页总开关关着（hop.txt 里 music=0）时整个不扫描、不写盘；
		-- 旧版 hop.txt 没有 music= 这一键按开着处理（只有明确 "0" 才停）
		local hop = rawget(_G, "HellBoxHop")
		local hcfg = type(hop) == "table" and hop.config or nil
		if type(hcfg) == "table" and hcfg.music == "0" then
			return
		end

		-- 回放模式下不播独存/车载音乐，直接切 idle 并跳过扫描与高频写盘
		local np = rawget(_G, "HellBoxNetPlayState")
		if type(np) == "table" and np.active == true then
			if G._last_sig ~= "idle:replay" then
				flush_idle("replay")
			end
			return
		end

		local t = now_sec()
		local sname, st = state_now()
		local in_game = (sname == "game" and type(st) == "table" and st.generated_level ~= nil)

		if not in_game then
			local sig = "idle:" .. tostring(sname)
			if sig ~= G._last_sig or (t - (G._last_write or -10)) >= HEARTBEAT_INTERVAL then
				G._session_gl = nil
				G._mission_start = nil
				G._max_alive = 0
				G._ever_alive = {}
				G._last_sig = sig
				G._last_write = t
				write_state(format_idle(sname))
			end
			return
		end

		if st.generated_level ~= G._session_gl then
			G._session_gl = st.generated_level
			G._mission_start = t
			G._max_alive = 0
			G._ever_alive = {}
		end
		if type(G._ever_alive) ~= "table" then
			G._ever_alive = {}
		end

		local elapsed = math.max(0, math.floor((t - (G._mission_start or t)) + 0.5))
		local total = 0
		local alive = 0
		local dead = 0
		local local_alive = 0
		local extracted = 0
		local driving_motor = 0
		local seated_motor = 0
		local driving_exo = 0
		local vehicle_label = "none"

		local ea = rawget(_G, "EntityAux")
		local players = type(st.players) == "table" and st.players or {}
		local mission_ended = is_mission_ended(st) and 1 or 0
		local reinforce_active = has_active_reinforce(st, players) and 1 or 0
		for _, p in pairs(players) do
			local go = type(p) == "table" and p.player_go or nil
			local ok_e, exists = pcall(go_exists, go)
			if ok_e and exists then
				total = total + 1
				local ok_ex, is_ex = pcall(go_get_bool, go, "has_extracted")
				local ok_av, av = pcall(go_get_val, go, "avatar_unit")
				local av_valid = ok_av and av or nil
				local is_extracted = (ok_ex and is_ex == true) or (av_valid and is_avatar_extracting(av_valid))
				if is_extracted then
					extracted = extracted + 1
				elseif av_valid and is_avatar_alive_on_field(av_valid) then
					alive = alive + 1
					G._ever_alive[go] = true

					-- 仅检查本机玩家（房主或客机本地控制的角色）是否驾驶载具
					local ok_own, owned = pcall(go_owned, go)
					if ok_own and owned then
						local_alive = 1
						local cst = get_comp_state(av_valid, "character")
						local vunit = type(cst) == "table" and cst.current_seat_unit or nil
						if vunit and unit_alive(vunit) and type(ea) == "table" and type(ea.has_component) == "function" then
							local ok_v, has_v = pcall(ea.has_component, vunit, "vehicle")
							if ok_v and has_v then
								local kind, vname = classify_vehicle(vunit)
								local sst = nil
								local ok_hs, has_s = pcall(ea.has_component, vunit, "seat")
								if ok_hs and has_s and type(ea.state) == "function" then
									local ok_ss, ss = pcall(ea.state, vunit, "seat")
									if ok_ss and type(ss) == "table" then
										sst = ss
									end
								end
								local is_driver = type(sst) == "table"
									and type(sst.seated_units) == "table"
									and (sst.seated_units[1] == av_valid)

								if kind == "motor" then
									seated_motor = 1
									if is_driver then
										driving_motor = 1
										vehicle_label = vname
									elseif vehicle_label == "none" then
										vehicle_label = vname
									end
								elseif kind == "exo" then
									if is_driver then
										driving_exo = 1
										if vehicle_label == "none" then
											vehicle_label = "exo"
										end
									end
								end
							end
						end
					end
				elseif (av_valid and is_avatar_dead(av_valid)) or G._ever_alive[go] then
					-- 仅把真实阵亡的潜兵计入 dead（刚进房在选装备/首次落地前不算阵亡）
					dead = dead + 1
				end
			end
		end

		if alive > (G._max_alive or 0) then
			G._max_alive = alive
		end

		local sig = table.concat({
			"game",
			total,
			alive,
			dead,
			local_alive,
			extracted,
			mission_ended,
			reinforce_active,
			G._max_alive or 0,
			driving_motor,
			seated_motor,
			driving_exo,
			vehicle_label,
		}, "|")

		if sig ~= G._last_sig or (t - (G._last_write or -10)) >= HEARTBEAT_INTERVAL then
			G._last_sig = sig
			G._last_write = t
			local payload = table.concat({
				"HBMUSIC1",
				"ts=" .. tostring(os.time()),
				"state=" .. tostring(sname),
				"in_game=1",
				"total=" .. tostring(total),
				"alive=" .. tostring(alive),
				"dead=" .. tostring(dead),
				"local_alive=" .. tostring(local_alive),
				"extracted=" .. tostring(extracted),
				"mission_ended=" .. tostring(mission_ended),
				"reinforce_active=" .. tostring(reinforce_active),
				"max_alive=" .. tostring(G._max_alive or 0),
				"elapsed=" .. tostring(elapsed),
				"driving_motor=" .. tostring(driving_motor),
				"seated_motor=" .. tostring(seated_motor),
				"driving_exo=" .. tostring(driving_exo),
				"vehicle=" .. tostring(vehicle_label),
			}, "\n") .. "\n"
			write_state(payload)
		end
	end

	local function install_hooks()
		local wm = rawget(_G, "WorldManager")
		if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G._wm_wrapped then
			local orig = wm.update
			G._wm_wrapped = function(self, dt, a1, a2)
				local t = now_sec()
				if t - (G._last_check or -10) >= CHECK_INTERVAL or t < (G._last_check or 0) then
					G._last_check = t
					pcall(collect_and_write)
				end
				return orig(self, dt, a1, a2)
			end
			wm.update = G._wm_wrapped
		end

		ensure_exit_hooks()

		local sd = rawget(_G, "shutdown")
		if type(sd) == "function" and not G._shutdown_wrapped then
			G._shutdown_wrapped = true
			rawset(_G, "shutdown", function(...)
				flush_idle("shutdown")
				return sd(...)
			end)
		end

		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.quit) == "function" and not G._quit_wrapped then
			local orig_q = app.quit
			G._quit_wrapped = pcall(function()
				app.quit = function(...)
					flush_idle("quit")
					return orig_q(...)
				end
			end)
		end
	end

	pcall(install_hooks)
end
