-- [hellbox start] 游戏开着、人在飞船上时，HellBox「训练」页点开始直接进训练关，不重开游戏（2026-11-16 V0.95，
-- 用户："训练我记得是开始游戏如果在飞船上也能直接进"；11-15 定过）。由 build.py 追加到 character_state_machine 末尾
-- （要在 training_loadout.lua 后面，它负责出发前弹选战备界面）。
--
-- 做法照游戏自带的开发菜单「手动输入种子」（menu_screen_training_manual_seed.lua 255 行）：飞船状态机直接
--   change_state("transition", {wanted_state = "mission_start", is_training = true, mission_seed = …})。
--   planet_name 写 "Autohost"，和以前「关游戏、-autohost 重开」进的训练关完全一样（training_loadout.lua 认这个名字弹选战备）。
--   这条路不走出发舱、不通知联机队友，所以房间里有别人（不是本机分屏的玩家）时拒掉，让 HellBox 提示。
--
-- 和 HellBox 怎么说话：文件，不走信箱表（不用扫内存，旧版 MOD 读不到就当没装这个功能）。
--   HellBox 写 %APPDATA%/Arrowhead/Helldivers/hellbox/start-training.txt：
--     HBSTART1
--     id=随机串
--     time=写的时刻（秒）
--     seed=地图编号
--   这里每 0.5 秒看一次，读到就删掉；超过 20 秒的请求不认（防止 HellBox 早关了，过很久才进飞船时突然开局）。
--   结果写 start-training-result.txt：id=…、result=ok / not_ship / not_host / teammates / busy / bad / error。
--   2026-11-22 用户定：游戏关着时点「开始」也要在线。以前 HellBox 用 -autohost 开游戏，游戏自己把联机方式设成 LAN
--     （state_main_menu.lua 549 行）= 离线。现在 HellBox 正常开游戏，请求多带 wait=1：没到飞船（主菜单、加载）或飞船正忙
--     就先记着，进飞船站稳 SHIP_SETTLE 秒后照常处理（一个人直接进、有队友设下一局）；WAIT_AGE 秒内没进飞船就作废。
--     没走「直接进关」这条路时，把 training-loadout.txt（进关前弹选战备的标记）删掉，免得留给以后。
--
-- 2026-11-19「选图」设为下一局（用户定：房间里有队友时像试炼场那样把这张图注入下一局，队友不用装 HellBox；
--   房主、队友都照常记经验和银河战争；一个人时照旧直接进关。docs/任务/HD1-033 2026-11-19 那几条）。
--   请求里带 mode=auto（新版 HellBox 都带）时，有联机队友不再回 teammates，而是回 armed：
--   - 原版飞船出发用的种子：有 selected_trial 就用它（state_menu.lua get_mission_seed 3113 行），出发舱也只有在
--     有 current_planet 或 selected_trial 时才打开（2062 行）。所以和「玩法」页真训练场一样写 selected_trial，
--     但它是普通关卡：没有 provinggrounds_seed（不走训练场规则、简报照普通任务），planet 按地图编号拆出来填。
--     飞船把种子广播给队友（rpc_on_mission_selected 1965 行），出发舱 → 简报 → 选装备 → 出发全是原版流程。
--   - current_planet 先拿掉：结算时（state_mission_end.lua 206、260 行）有它就会把这一关算成这颗星的任务完成。
--     拿掉的星球同时存进这个 trial 的 hb_planet（跟着存档走，游戏中途关掉下次开也能放回去）。
--   - is_training 不碰（照常 false）：经验、银河战争照常记。is_last_mission 设成 false（trial 那条路原版不改它）。
--   - 出发时种子对上就算用掉；回到飞船把 trial 去掉、星球放回去。房主在星图上选了别的星球 / 别的训练场 = 这次作废；
--     只是被原版菜单清掉（开了星图又退出来）就再放回去。
--   - trial 带 hellbox 字段：玩法页 hellbox_play.lua 的 ours() 也认，服务器训练场名单那一步不会把它清掉（那边的保护共用）。
do
	local G = HellBoxStart or {}

	HellBoxStart = G

	local MAX_AGE = 20
	local WAIT_AGE = 600 -- 【用户 2026-11-22】游戏关着时点「开始」：开游戏、进飞船最多等 10 分钟（和选战备标记的 10 分钟一样）
	local SHIP_SETTLE = 3 -- 【暂定】进飞船后等几秒再开，飞船和房间先建好
	local OBJ_KEY = "hellbox_obj"
	local MAX_CUSTOM_OBJ = 8

	-- ------------------------------------------------------------ 选图「大图」自选任务（单人直接生效，联机经大厅数据同步给装了 HellBox 的队友）
	local function parse_obj_spec(spec)
		if type(spec) ~= "string" or spec == "" then
			return nil
		end

		local items, total = {}, 0

		for part in spec:gmatch("[^,]+") do
			local name, cnt = part:match("^([a-z0-9_]+):(%d+)$")
			cnt = tonumber(cnt)

			if name and cnt and cnt >= 1 then
				local take = math.min(math.floor(cnt), MAX_CUSTOM_OBJ - total)

				if take > 0 then
					items[#items + 1] = { name = name, count = take }
					total = total + take
				end

				if total >= MAX_CUSTOM_OBJ then
					break
				end
			end
		end

		if #items == 0 then
			return nil
		end

		return items
	end

	local function lobby_api_of(lobby)
		if type(lobby) ~= "table" or not lobby.lobby then
			return nil
		end

		local ok, api = pcall(function()
			return lobby.is_lan and LanLobby or SteamLobby
		end)

		return ok and api or nil
	end

	local function publish_obj_lobby(text)
		text = text or ""

		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or not lobby.lobby then
			G.pub_lobby = nil
			G.pub_obj = nil

			return
		end

		if G.pub_lobby ~= lobby.lobby then
			G.pub_lobby = lobby.lobby
			G.pub_obj = nil
		end

		if G.pub_obj == text then
			return
		end

		local ok_h, is_host = pcall(lobby.is_host, lobby)

		if not (ok_h and is_host) then
			return
		end

		local api = lobby_api_of(lobby)

		if api and type(api.set_data) == "function" then
			local ok = pcall(api.set_data, lobby.lobby, OBJ_KEY, text)

			if ok then
				G.pub_obj = text
			end
		end
	end

	local function clear_custom_obj()
		G.custom_obj = nil
		publish_obj_lobby("")
	end

	local function set_custom_obj(seed, raw_spec)
		local items = parse_obj_spec(raw_spec)

		if not items then
			clear_custom_obj()

			return
		end

		G.custom_obj = {
			seed = seed,
			raw = raw_spec,
			items = items,
			entered_game = false
		}
		publish_obj_lobby(tostring(seed) .. "|" .. raw_spec)
	end

	-- 这一关实际在用的自选任务原文（"名字:个数,..."），没有就 nil。
	-- 2026-12-03 录像也要记它（netrec.lua 写进文件头）：自选任务会改目标、改地图生成，回放不按同一份生成，
	--   关卡实体编号就和录像对不上，回放会把录像里的数据套到别的物件上（nil 报错）。
	local function active_custom_obj_spec_for(seed)
		local co = G.custom_obj

		if type(co) == "table" and co.seed == seed and type(co.items) == "table" and #co.items > 0 and type(co.raw) == "string" then
			return co.raw
		end

		-- 客机读取房主通过房间数据广播的自选任务
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) == "table" and lobby.lobby then
			local ok_h, is_host = pcall(lobby.is_host, lobby)

			if not (ok_h and is_host) then
				local api = lobby_api_of(lobby)

				if api and type(api.data) == "function" then
					local ok, raw = pcall(api.data, lobby.lobby, OBJ_KEY)

					if ok and type(raw) == "string" and raw ~= "" then
						local s_str, spec = raw:match("^(%d+)|(.+)$")

						if tonumber(s_str) == seed and parse_obj_spec(spec) then
							return spec
						end
					end
				end
			end
		end

		return nil
	end

	G.custom_obj_spec_for = active_custom_obj_spec_for

	-- 回放中（netplay.lua 置 HellBoxNetPlayState.active）：只认录像文件头里记的那份，不看本机 / 房间里现在的设置。
	-- 旧录像没记 = 当原版生成（返回 nil）。
	local function replay_custom_obj()
		local np = rawget(_G, "HellBoxNetPlayState")

		if type(np) ~= "table" or np.active ~= true then
			return false, nil
		end

		local hdr = type(np.nrec) == "table" and np.nrec.header or nil
		local spec = type(hdr) == "table" and hdr.hb_custom_obj or nil

		return true, (type(spec) == "string" and spec ~= "") and parse_obj_spec(spec) or nil
	end

	local function active_custom_obj_for(seed)
		local co = G.custom_obj

		if type(co) == "table" and co.seed == seed and type(co.items) == "table" and #co.items > 0 then
			return co.items
		end

		-- 客机读取房主通过房间数据广播的自选任务
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) == "table" and lobby.lobby then
			local ok_h, is_host = pcall(lobby.is_host, lobby)

			if not (ok_h and is_host) then
				local api = lobby_api_of(lobby)

				if api and type(api.data) == "function" then
					local ok, raw = pcall(api.data, lobby.lobby, OBJ_KEY)

					if ok and type(raw) == "string" and raw ~= "" then
						local s_str, spec = raw:match("^(%d+)|(.+)$")

						if tonumber(s_str) == seed then
							return parse_obj_spec(spec)
						end
					end
				end
			end
		end

		return nil
	end

	local function shallow_copy_tile(t)
		local out = {}

		for k, v in pairs(t) do
			out[k] = v
		end

		return out
	end

	local function tile_has_objective(tile, obj_name)
		if type(tile) ~= "table" or type(tile.objectives) ~= "table" then
			return false
		end

		for _, o in ipairs(tile.objectives) do
			if type(o) == "table" and o.name == obj_name then
				return true
			end
		end

		return false
	end

	local function is_hellbox_selected_map(sg)
		if type(sg) ~= "table" then
			return false
		end

		local seed = sg.mission_seed

		if sg.planet_name == "Autohost" then
			return true
		end

		if seed ~= nil then
			if (type(G.map) == "table" and G.map.seed == seed)
					or (type(G.map_used) == "table" and G.map_used.seed == seed)
					or G.played_seed == seed
					or G.started_seed == seed then
				return true
			end
		end

		local sm = rawget(_G, "SaveManager")

		if type(sm) == "table" and type(sm.get) == "function" then
			local ok_t, tr = pcall(sm.get, sm, "selected_trial")

			if ok_t and type(tr) == "table" and tr.hellbox == "map" and (seed == nil or tr.seed == seed) then
				return true
			end
		end

		return false
	end

	-- 2026-12-10：HellBox 选图（单人直进 Autohost / 联机 selected_trial 无 current_planet）进普通大图时，
	-- 原版流程会把 num_research_samples 设为 0（Lua 中 0 为真值，导致 StateGame.setup_world 跳过按难度兜底计算）。
	-- 在 StateGame.setup_world 执行前把选图带进来的 0 还原成原版按难度计算的样本数，使大图正常刷样本并兼容 E191 样本倍率。
	function G.restore_map_samples(sg, difficulty)
		if type(sg) ~= "table" or not sg.is_server then
			return false
		end

		if sg.provinggrounds_seed and sg.provinggrounds_seed ~= 0 then
			return false
		end

		local np = rawget(_G, "HellBoxNetPlayState")

		if type(np) == "table" and np.active == true then
			return false
		end

		if type(sg.num_research_samples) == "number" and sg.num_research_samples > 0 then
			return false
		end

		if not is_hellbox_selected_map(sg) then
			return false
		end

		local ds = rawget(_G, "DifficultySettings")
		local gs = rawget(_G, "GameSettings")

		if type(ds) ~= "table" or type(ds.get_mission_type) ~= "function"
				or type(gs) ~= "table" or type(gs.get_num_research_samples_for_planet) ~= "function" then
			return false
		end

		local ok_mt, mtype = pcall(ds.get_mission_type, sg.mission_seed)

		if not (ok_mt and mtype == "mission") then
			return false
		end

		local diff = tonumber(difficulty)

		if (not diff or diff <= 0) and type(ds.get_mission_difficulty) == "function" and sg.mission_seed ~= nil then
			local ok_d, d = pcall(ds.get_mission_difficulty, sg.mission_seed)

			if ok_d and tonumber(d) and tonumber(d) > 0 then
				diff = tonumber(d)
			end
		end

		diff = diff or 1

		local ok_n, cnt = pcall(gs.get_num_research_samples_for_planet, diff, 1)

		if ok_n and type(cnt) == "number" and cnt > 0 then
			sg.num_research_samples = cnt
			sg._hb_map_samples_restored = cnt

			return true
		end

		return false
	end

	local function hook_map_samples()
		local sg = rawget(_G, "StateGame")

		if type(sg) ~= "table" or type(sg.setup_world) ~= "function" or rawget(sg, "_hb_start_samples_hooked") then
			return
		end

		local orig_sw = sg.setup_world

		sg.setup_world = function(self, difficulty, ...)
			pcall(G.restore_map_samples, self, difficulty)

			return orig_sw(self, difficulty, ...)
		end
		sg._hb_start_samples_hooked = true
	end

	local function hook_custom_objectives()
		local gl = rawget(_G, "GeneratedLevel")

		if type(gl) ~= "table" or type(gl.generate_mission) ~= "function" or rawget(gl, "_hb_custom_obj_hooked") then
			return
		end

		local orig_gen = gl.generate_mission

		gl.generate_mission = function(self, ...)
			if type(self) == "table" and self.mission_type_name == "mission" then
				local items = nil

				if rawget(_G, "_hb_map_preview_generating") then
					local prev_spec = rawget(_G, "_hb_map_preview_obj_spec")

					if type(prev_spec) == "string" and prev_spec ~= "" then
						items = parse_obj_spec(prev_spec)
					end
				else
					local replaying, rep_items = replay_custom_obj()

					if replaying then
						items = rep_items
					else
						items = active_custom_obj_for(self.seed)
					end
				end

				if items and type(self.environment) == "table" and type(self.environment.mission) == "table" then
					local orig_list = self.environment.mission
					local diff = tonumber(self.difficulty) or 1
					local plan = {}

					for _, item in ipairs(items) do
						local fit, any = {}, {}

						for _, tile in ipairs(orig_list) do
							if tile_has_objective(tile, item.name) then
								any[#any + 1] = tile

								local dr = tile.difficulty_range

								if type(dr) ~= "table" or ((tonumber(dr.min) or 1) <= diff and diff <= (tonumber(dr.max) or 15)) then
									fit[#fit + 1] = tile
								end
							end
						end

						local pool = (#fit > 0) and fit or any

						if #pool > 0 then
							plan[#plan + 1] = { pool = pool, count = item.count }
						end
					end

					if #plan > 0 then
						local ds_tbl = rawget(_G, "DifficultySettings")
						local gls = rawget(_G, "GeneratedLevelSettings")
						local oi = type(gls) == "table" and type(gls.mission) == "table" and gls.mission.objective_info or nil
						local orig_calc = ds_tbl and ds_tbl.calculate_mission_points
						local orig_max_obj = oi and oi.max_objectives
						local orig_max_uniq = oi and oi.max_unique_objectives

						local ok, err = pcall(function()
							if ds_tbl then
								ds_tbl.calculate_mission_points = function()
									return 1
								end
							end

							if oi then
								oi.max_objectives = 1
								oi.max_unique_objectives = 10
							end

							for _, step in ipairs(plan) do
								for _ = 1, step.count do
									local idx = (self.random and #step.pool > 1) and self.random:random(1, #step.pool) or 1
									local tile = shallow_copy_tile(step.pool[idx])

									tile.cost = 1
									tile.max_amount = 1
									tile.hidden = nil
									tile.difficulty_range = { min = 1, max = 15 }
									self.environment.mission = { tile }
									orig_gen(self)
								end
							end
						end)

						self.environment.mission = orig_list

						if ds_tbl and orig_calc then
							ds_tbl.calculate_mission_points = orig_calc
						end

						if oi then
							oi.max_objectives = orig_max_obj
							oi.max_unique_objectives = orig_max_uniq
						end

						if ok then
							return
						end

						if rawget(_G, "HellBoxLog") then
							pcall(HellBoxLog, "hellbox_start", "custom_obj err: " .. tostring(err))
						end
					end
				end
			end

			return orig_gen(self, ...)
		end

		gl._hb_custom_obj_hooked = true
	end

	local function dir()
		local appdata = os.getenv and os.getenv("APPDATA")

		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function answer(id, result)
		local d = dir()
		local f = d and io.open(d .. "start-training-result.tmp", "wb")

		if not f then
			return
		end

		f:write("id=" .. tostring(id) .. "\nresult=" .. result .. "\n")
		f:close()
		os.remove(d .. "start-training-result.txt")
		os.rename(d .. "start-training-result.tmp", d .. "start-training-result.txt")
	end

	local function take_request()
		local d = dir()
		local path = d and (d .. "start-training.txt")
		local f = path and io.open(path, "rb")

		if not f then
			return nil
		end

		local text = f:read("*a") or ""

		f:close()
		os.remove(path)

		if not text:match("^HBSTART1") then
			return nil
		end

		local req = {}

		for line in text:gmatch("[^\r\n]+") do
			local k, v = line:match("^([%w_]+)=(.*)$")

			if k then
				req[k] = v
			end
		end

		return req
	end

	-- 现在能不能直接进：返回 nil = 能（附带飞船对象），否则返回原因
	local function check()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if not sm or sm:get_current_state_name() ~= "menu" then
			return "not_ship"
		end

		local ship = sm:get_current_state()

		if type(ship) ~= "table" or type(ship.get_active_players) ~= "function" then
			return "not_ship"
		end

		if not ship.is_server then
			return "not_host"
		end

		-- 出发舱倒计时 / 任务简报 / 选装备 / 正在出发：别插队
		local ms = ship.menu_state

		if ms ~= nil and ms ~= ship.MENU_STATE_INVALID and ms ~= ship.MENU_STATE_HOST_IN_CAMPAIGN then
			return "busy"
		end

		local players = ship:get_active_players()

		for _, p in ipairs(players) do
			if not p.owned then
				return "teammates", ship
			end
		end

		return nil, ship, sm, players
	end

	-- ------------------------------------------------------------ 选图：设为下一局（2026-11-19）
	local function mine(t)
		return type(t) == "table" and t.hellbox == "map"
	end

	local function map_trial(seed, planet, id)
		local p = DifficultySettings.get_mission_params(seed)

		return {
			unlocked = true,
			index = 1,
			seed = seed,
			name = "HellBox",
			hellbox = "map",
			hellbox_map = id,
			hb_planet = planet,
			planet = {
				region = 0,
				name = type(planet) == "table" and planet.name or "city_superearth",
				difficulty = p.difficulty,
				enemy = p.enemy,
				environment = p.environment,
				environment_variant = p.environment_variant,
				shading_environment = p.shading_environment,
				seed = seed
			}
		}
	end

	-- 去掉我们的 trial，原来的星球放回去（只在现在没有星球时放，别盖掉房主新选的）
	local function disarm_map()
		local t = SaveManager:get("selected_trial")
		local planet = G.map and G.map.planet

		if mine(t) then
			SaveManager:set("selected_trial", nil)

			if t.hb_planet ~= nil then
				planet = t.hb_planet
			end
		end

		if mine(SaveManager:get("last_trial")) then
			SaveManager:set("last_trial", nil)
		end

		if planet ~= nil and SaveManager:get("selected_trial") == nil and SaveManager:get("current_planet") == nil then
			SaveManager:set("current_planet", planet)
		end
	end

	local function arm_map(ship, seed, id)
		local cur = SaveManager:get("selected_trial")
		local planet = SaveManager:get("current_planet")

		if mine(cur) and planet == nil then
			planet = cur.hb_planet -- 已经设过一张：换图时原来的星球接着带上
		end

		local trial = map_trial(seed, planet, id)

		SaveManager:set("dropzone_position", nil)
		SaveManager:set("selected_trial", trial)
		SaveManager:set("current_planet", nil)
		ship.is_last_mission = false

		G.map = { id = id, seed = seed, planet = planet, trial = trial }
		G.map_used = nil
		G.map_state = "armed"
	end

	local function map_tick()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if not sm then
			return
		end

		local name = sm:get_current_state_name()
		local state = sm:get_current_state()

		if name == "menu" and type(state) == "table" then
			if G.custom_obj and G.custom_obj.entered_game then
				clear_custom_obj()
			end

			if G.map_used then
				-- 打完回到飞船：恢复原样
				G.map = G.map_used
				disarm_map()
				G.map, G.map_used = nil, nil
				G.map_state = "done"
				clear_custom_obj()

				return
			end

			local t = SaveManager:get("selected_trial")

			if G.map then
				if not state.is_server then
					disarm_map()
					G.map = nil
					G.map_state = "cancelled"
					clear_custom_obj()
				elseif mine(t) then
					state.is_last_mission = false

					-- 别的模块（比如玩法页真训练场撤掉时）把星球放回来了：收进 trial 里，别让结算把这一关记到它头上
					local cur = SaveManager:get("current_planet")

					if cur ~= nil then
						G.map.planet = cur
						G.map.trial.hb_planet = cur
						t.hb_planet = cur
						SaveManager:set("selected_trial", t)
						SaveManager:set("current_planet", nil)
					end
				elseif t == nil and SaveManager:get("current_planet") == nil then
					-- 被原版菜单清掉了（开了星图又退出来）：放回去，还是下一局
					SaveManager:set("selected_trial", G.map.trial)
				else
					-- 房主在星图上选了别的星球 / 别的训练场：这次作废，星球交给原版管
					G.map = nil
					G.map_state = "cancelled"
					clear_custom_obj()
				end
			elseif mine(t) then
				-- 上次设了没打就关了游戏（存档里还留着）：放回原来的星球
				disarm_map()
				clear_custom_obj()
			end
		elseif (name == "mission_start" or name == "game") and type(state) == "table" then
			if name == "game" and G.custom_obj and state.mission_seed == G.custom_obj.seed then
				G.custom_obj.entered_game = true
			end

			if G.map and state.mission_seed == G.map.seed then
				G.map_used = G.map
				G.map = nil
				G.played_seed = G.map_used.seed -- 战绩（hellbox_results.lua）认这一关是「选图」
				G.map_state = "used"
			end
		end
	end

	local function drop_loadout_flag()
		local d = dir()

		if d then
			os.remove(d .. "training-loadout.txt")
		end
	end

	local function serve()
		local req = take_request()

		if req then
			G.pending = nil -- 新请求顶掉还在等的
		else
			req = G.pending

			if not req then
				return
			end
		end

		local id = req.id or "?"
		local stamp = tonumber(req.time)
		local seed = tonumber(req.seed)
		local waiting = req.wait == "1"

		if not stamp or math.abs(os.time() - stamp) > (waiting and WAIT_AGE or MAX_AGE) then
			G.last = "stale"
			G.pending = nil

			if waiting then
				drop_loadout_flag()
			end

			return -- 太旧：HellBox 早就当超时了，不回
		end

		if not seed or seed < 0 or seed ~= math.floor(seed) then
			G.pending = nil
			answer(id, "bad")

			return
		end

		local why, ship, sm, players = check()
		local strong = rawget(_G, "HellBoxStrong")

		if waiting then
			if why == "not_ship" or why == "busy" then
				G.pending = req -- 还没到飞船 / 飞船正忙：记着，下次再看

				if why == "not_ship" then
					G.ship_since = nil
				end

				return
			end

			local now = Application.time_since_launch()

			G.ship_since = G.ship_since or now

			if now - G.ship_since < SHIP_SETTLE then
				G.pending = req

				return
			end

			G.pending = nil
			G.ship_since = nil

			if why ~= nil then
				drop_loadout_flag() -- 不是一个人直接进关（设下一局 / 不是房主…）：选战备标记用不上
			end
		end

		-- 2026-11-25「变强」：新请求先把上一次的设置清掉，下面一个人直接进关成功才按这次的设（hellbox_strong.lua）
		if strong and strong.arm then
			strong.arm(nil)
		end

		if why == "teammates" and req.mode == "auto" then
			-- 2026-11-19 选图：有联机队友 → 设为下一局（房主走出发舱照常出发）
			local ok, err = pcall(arm_map, ship, seed, id)

			if not ok then
				clear_custom_obj()
				answer(id, "error")
				error(err, 0)
			end

			set_custom_obj(seed, req.objectives)
			G.last = "armed"
			answer(id, "armed")

			return
		end

		if why then
			G.last = why
			answer(id, why)

			return
		end

		if G.map then
			-- 一个人直接进关：之前设的下一局作废（星球放回去）
			disarm_map()
			G.map = nil
			G.map_state = "cancelled"
		end

		set_custom_obj(seed, req.objectives)

		G.started_seed = seed

		local ok, err = pcall(function()
			SaveManager:set("dropzone_position", nil)
			sm:change_state("transition", {
				wanted_state = "mission_start",
				is_training = true,
				planet_name = "Autohost",
				mission_seed = seed,
				active_players = players,
				reserved_slots = {},
				game_id = math.create_weak_unique_identifier()
			})
		end)

		if not ok then
			clear_custom_obj()
			answer(id, "error")
			error(err, 0)
		end

		if strong and strong.arm and (req.wave or req.revive) then
			strong.arm(seed, req.wave, req.revive == "1")
		end

		G.last = "ok"
		G.started = (G.started or 0) + 1

		answer(id, "ok")
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.tick then
		local orig = wm.update
		local next_check = 0

		G.tick = function(self, ...)
			local now = Application.time_since_launch()

			if now >= next_check then
				local boot = rawget(_G, "Boot")
				local sm = type(boot) == "table" and boot.state_machine
				local in_game = type(sm) == "table" and sm.current_state_name == "game"
				next_check = now + (in_game and 2.0 or 0.5)

				pcall(hook_custom_objectives)
				pcall(hook_map_samples)

				if not in_game or G.pending ~= nil then
					local ok, err = pcall(serve)

					if not ok then
						G.last = "error"

						if rawget(_G, "HellBoxLog") then
							HellBoxLog("hellbox_start", err)
						end
					end

					ok, err = pcall(map_tick)

					if not ok and rawget(_G, "HellBoxLog") then
						HellBoxLog("hellbox_start map", err)
					end
				end
			end

			return orig(self, ...)
		end
		wm.update = G.tick
	end
end
