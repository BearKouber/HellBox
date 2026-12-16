-- [hellbox play] HellBox「玩法」页（2026-11-16 V0.95，用户要训练场的特殊玩法：晚上、换弹随机换枪、自动落红色战备……
-- 「两个确实可以都做」）。由 build.py 追加到 character_state_machine 末尾。两样东西：
--
-- 一、真训练场（联机版）：用游戏自己的训练场（proving grounds）那条路。
--   飞船（StateMenu）出发用的种子来自存档里的 selected_trial（原来的训练场选关菜单写它，state_menu.lua 3099～3120 行）；
--   有它时飞船把任务和第二个编号（provinggrounds_seed）广播给队友（rpc_on_mission_selected，1965 行），出发舱 → 简报
--   （写训练场名字和两个模式）→ 选装备（按模式强制发装备）→ 出发，全是原版流程，队友不用装 HellBox。
--   这里照训练场菜单 generate_trials（menu_screen_provinggrounds_mission.lua 237 行）的写法拼一个 trial 写进 selected_trial：
--     地图编号 = DifficultySettings.modulate_seed(时间, 光照, 环境 5 = 训练场, 变体 1, 种族, 类型 3（据点防守 4）, 难度, 地形号)
--     第二个编号 = ProvinggroundsSettings.modulate_seed_flat_indicies(目标, 装备规则, 场上事件)
--   同时清掉 current_planet（原菜单也这样，任务结束才不会把成绩记到战役星球上），并把飞船 is_training 设成 true
--   （不推进战役、不上传）。离开飞船进了这一关就算用掉；回到飞船时把 selected_trial 去掉、current_planet 放回原来那颗。
--   训练场菜单进飞船时会向服务器要「今天的训练场」，不在名单里的 selected_trial 会被清掉（3013 行）；这里挂一层，
--   我们的 trial 不让它清。
--   只有房主能设。
--
-- 二、自定义（HellBox 版）：任何关卡都带，不改关卡本身。
--   场上事件（红色轰炸 / 蓝色支援 / EMP）：房主这边用游戏自己的 ProvingGroundsModifiersManager 再开一份，每帧 update，
--     落下来的东西是房主生成的，全队同步。原版每次只盯一个人（传进去的列表里最后一个）；这里每帧随机给一个活着的队友，
--     轮到谁炸谁。EMP 的那个球只在虫族、生化人的资源包里（race_bugs / race_cyborgs），光能者关卡不开 EMP。
--     真训练场关卡自己有一份，这里不再叠。
--   装备规则：现在只接了「换弹随机换枪」（reload_surprise）：给自己控制的潜兵的 character 状态设 reload_surprise，
--     换弹时游戏自己的那段（character_state_reload.lua 153 行）换枪。只对装了 HellBox 并开着的人有效。
--
--   V0.97（2026-11-18 用户定，docs/任务/HD1-033-玩法页方案.md 第四节 2）：场上事件可以叠加，event= 改成逗号隔开的一串。
--   - 随机掉落 drop（代替红色轰炸 / 蓝色支援）：掉哪些战备由 HellBox 的 drop= 给（逗号隔开的战备名）。房主这边自己数时间，
--     照原版两个事件的节奏：打击类（stratagem_type = offensive）落完等 15 秒 + 它的呼叫时间、呼叫时间不到 2 秒多给 2 秒
--     （照 orbital_bombardments），别的等 20 秒（照 orbital_support）；每次随机挑一个活着的队友，在他身边 4～10 米落
--     （SpatialSpawnUtlity.generate_points_in_donut，同原版）。落法同原版 spawn_stratagem：生一个 flare_01，带 stratagem_id、
--     has_been_thrown。没有扔它的人（owner_unit = nil）。增援、求救信标不落（DROP_BAN）：增援要发复活消息带扔的人，
--     求救信标会把房间改成公开。旧的 event=orbital_bombardments / orbital_support 当成掉全部打击类 / 支援类。
--   - EMP 照旧用游戏的 ProvingGroundsModifiersManager（只在虫族、生化人关卡）。
--   - 装了才有的四个（打中回弹药、神射手、超级靴子、以牙还牙）：游戏的写法是 generated_level.provinggrounds_params.sub_modifier
--     == 某个名字（只能等于一个），所以不去改关卡，而是在游戏判断它的那几个函数调用期间临时给 provinggrounds_params 一个
--     { sub_modifier = 名字 }，调用完马上拿掉（只在本来没有 provinggrounds_params、也就是不是真训练场的时候）：
--       神射手 marksman：FirearmComponent.reload_slave / remake_raycast、FlameweaponComponent.reload_slave、
--         BeamweaponComponent.reload_slave
--       超级靴子 super_boots（2026-11-23 用户改）：不再用游戏那套，改成 HellBox 自己在 boots_update 里做：
--         自带心肺加速器（体力不消耗）+ 受到伤害 +50%
--       以牙还牙 what_goes_around：HealthComponent.command_master、HealthComponent.filter_slave_command
--       打中回弹药 get_ammo_from_hits_double_reload_time：游戏在 Firearm / Flameweapon 的 init 按关卡种子设
--         get_ammo_from_hits_half_magazine；这里记下每个实例，开关时直接改这个标记。
--     以牙还牙在 HealthComponent.command_master / filter_slave_command 里判断（超级靴子改走 boots_update 以后，两边不再抢）。
--   - 副武器换成军刀 sidearm_saber（2026-11-21 用户要，装了才有）：见 saber_update。游戏「只能近战」把军刀放主武器格；
--     军刀自己的设置标着 sidearm = true、sword = true（倒地时游戏也认「手枪格里是刀」），模型和手枪在同一个包 mission_common，
--     每关都在。办法和填弹惊喜换枪一样，给自己控制的潜兵发 inventory 的 set_weapon，只换手枪格（旧手枪没有掉落物，直接没了）。
--
--   V0.97 第 ③ 步 环境：鬼城（env=ghost_town，只对装了 HellBox 并选了鬼城的电脑生效，没装的人看正常光照）。
--   游戏的鬼城 = GeneratedLevel 把 time_of_day 设成 "ghost_town"（generated_level.lua 47 行，只有真训练场的鬼城事件才会）。
--   time_of_day 全游戏只有 4 处读：spawn_levels 挑时间段灯光 object set（1923 行）、character_component（306 行）、
--   vehicle_component（263 行）开手电筒 + 设 flow 变量 ghost_town、tutorial_npc_component（教程，不管）。另外 shading_environment_setting
--   （天空 / 雾的配色名，generated_level.lua 2021 行、environment_area_manager 267 行读）鬼城时跟着是 "ghost_town"。
--   关键：spawn_levels 每块地图用关卡主随机数 random 挑一个时间段 set（1960 行），所以不能让它看到 ghost_town（会少一次随机数，
--   后面的挑选全错位，和没装的人地图对不上）。做法：spawn_levels 照原样用原来的 time_of_day（dawn/day/dusk/night）跑完，
--   随机数的调用次数和顺序和原版完全一样；只在它调 world_proxy:load_level_with_object_sets 时把传进去的 set 名单里
--   「名字里带原 time_of_day 的」那一个（就是它刚挑的时间段灯光，别的 set 名字都不含时间名，见 1921～1960 行的分支顺序）拿掉。
--   spawn_levels 回来以后再把 generated_level.time_of_day 改成 "ghost_town"：之后出生的角色 / 载具照游戏原本的代码开手电、设 flow 变量。
--   2026-11-19 发行抢先版改：时间段灯光那一套不再拿掉（没装 HellBox 的客机进来房主会闪退），改成照原版装、装完藏起来关灯，
--   见下面 hide_tod_units。
--   真训练场（有 provinggrounds_params）、本来就是鬼城的不动；出错时恢复原样。
--
--   V0.97 第 ⑥ 步 客机跟随房主：上面「装了才有」的那些（换弹惊喜、打中回弹药 / 神射手 / 超级靴子 / 以牙还牙、鬼城；配装块在
--   host_loadout.lua）现在谁说了算：
--   - 房主 / 单机 / 本机分屏：用自己的 play.txt。当房主时把「换弹惊喜 / 事件 / 环境」写进 Steam 房间数据 hellbox_play
--     （格式 1|开着没|换弹惊喜|事件逗号串|环境；HellBox 版关着写 1|0|||）。V0.96 的队友只认 hellbox_lo，多一个键不影响；
--     V0.97 的队友读到 V0.96 房主（没有这个键）当「房主没开」，不会坏。
--     环境（鬼城）是生成地图时定的：打开一关以后房间数据里的环境冻结成这一关实际用的（房主中途改了，这一关不变，下一关才变；
--     中途进来的队友读到的也是这一关的）。
--   - 在别人房间里：play.txt 的 follow=1（默认）时，照房主房间数据里的来，自己的设置不生效；follow=0 时都不开（照普通玩）；
--     读不到房间数据 / 房主没装 HellBox：都不开。出怪、怪物属性、随机掉落、EMP 是房主那边做的，不受这个开关影响。
--     生成地图（GeneratedLevel.spawn_levels）进来时先同步读一次房间数据，再决定要不要装鬼城。
--   - 回到自己房间 / 自己当房主：马上恢复用自己的。
--   「这一关实际的」和「下一关打算用的」分开（V0.97 用户定：HellBox 版的设置一律下一关生效）：一关开打时（GeneratedLevel.spawn_levels）
--   把当时生效的设置抄一份定下来（G.frozen：换弹惊喜 / 四个装了才有的 / 随机掉落和 EMP 是否开 / 掉落名单 / 环境 / 客机跟随与否），
--   整关不变，所有地方（事件、武器标记、鬼城、给客机的广播）都读这一份；房主 / 自己中途改设置、关总开关、客机中途切
--   「跟随 / 照原版」都等下一关。在关卡里房主广播的就是这一份（含环境、事件），迟加入的客机和房主一致；回飞船（这份清掉）
--   才按最新设置广播。键的格式没变，V0.96 / 旧客机照常读。
--   状态（play-status.txt）多 role=host|guest|none、follow=1|0、host_state=ok|old|none|err、host=（房主写的原串）。
--
-- 和 HellBox 怎么说话：%APPDATA%/Arrowhead/Helldivers/hellbox/play.txt（HellBox 写，0.5 秒看一次，内容变了才重读）：
--   HBPLAY1
--   custom=1 / 0            HellBox 版开没开
--   cond=reload_surprise    HellBox 版装备规则（空 = 不改）
--   event=drop,emp,marksman      HellBox 版场上事件，逗号隔开（空 = 不改；V0.97 起可以几个一起）
--   env=ghost_town          HellBox 版环境（V0.97 第 ③ 步；空 = 原版）
--   follow=1 / 0            当客机时跟不跟房主的玩法（V0.97 第 ⑥ 步；默认 1，没这一行也当 1）
--   drop=stratagem_airstrike,…    随机掉落会掉哪些战备（V0.97）
--   trial=随机串            真训练场：设为下一局（空 = 不要 / 取消）；每点一次「设为下一局」换一个串
--   race=bugs  tod=night  diff=2  chal=survivors  pcond=reload_surprise  pmod=emp  terrain=12345
-- 结果写 play-status.txt：trial=串、state=armed / used / done / none / not_host / bad、why=、events=（这一关在跑的事件）、
--   role= / follow= / host_state= / host=（第 ⑥ 步，见上）
-- 2026-12-04（批次 0d，用户定「中途换房主这一局沿用老房主的配置」）：当客机跟随房主时一直留一份房主的玩法（G.inherit_play）；
--   这一局中途换我当房主（HellBoxRoomGate.inherit_round()）时 live() 返回这份：广播、事件、hex_play、分头行动都照老房主的，
--   关卡里本来就用这一关定下的 G.frozen（客机时定的 = 老房主的），这份补上结算画面那段；回飞船再按自己的 play.txt。
--   play-status.txt 多一项 inherit=1 给界面显示「这一局沿用原房主的配置」。
do
	local G = HellBoxPlay or {}

	HellBoxPlay = G
	G.cfg = G.cfg or { custom = false }

	local function dir()
		local appdata = os.getenv and os.getenv("APPDATA")

		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function log(err)
		if rawget(_G, "HellBoxLog") then
			HellBoxLog("hellbox_play", err)
		end
	end

	-- ------------------------------------------------------------ 读设置 / 写状态
	local function read_cfg()
		local d = dir()
		local f = d and io.open(d .. "play.txt", "rb")

		if not f then
			return
		end

		local text = f:read("*a") or ""

		f:close()

		if text == G.text or not text:match("^HBPLAY1") then
			return
		end

		G.text = text

		local c = {}

		for line in text:gmatch("[^\r\n]+") do
			local k, v = line:match("^([%w_]+)=(.*)$")

			if k then
				c[k] = v
			end
		end

		c.custom = c.custom == "1"
		c.follow = c.follow ~= "0"
		c.events = {}

		for name in (c.event or ""):gmatch("[^,%s]+") do
			c.events[name] = true
		end

		c.env = (c.env or ""):match("^%s*(.-)%s*$")
		c.drop_list = {}

		for name in (c.drop or ""):gmatch("[^,%s]+") do
			c.drop_list[#c.drop_list + 1] = name
		end

		G.cfg = c
	end

	-- 写好的临时文件换成正式文件，成功才返回 true。Windows 的 os.rename 不能盖掉已有文件：先直接改名；不行就把旧的挪成 .bak、
	-- 新的改过去，新的改不过去再把旧的挪回来（失败时尽量留着上一份）。
	local function swap_in(tmp, final)
		if os.rename(tmp, final) then
			return true
		end

		local bak = final .. ".bak"

		os.remove(bak)

		local had = os.rename(final, bak)

		if os.rename(tmp, final) then
			os.remove(bak)

			return true
		end

		if had then
			os.rename(bak, final)
		end

		os.remove(tmp)

		return false
	end

	local function write_status(fields)
		local d = dir()

		if not d then
			return
		end

		local parts = { "HBPLAYST1" }

		for _, k in ipairs({ "trial", "state", "why", "events", "role", "follow", "host_state", "host", "host_cmod_cards", "host_cmod_code", "host_name", "host_follow", "room", "mixed", "mixed_round", "host_cam", "inherit" }) do
			parts[#parts + 1] = k .. "=" .. tostring(fields[k] or "")
		end

		local text = table.concat(parts, "\n") .. "\n"

		if text == G.status_text then
			return
		end

		local f = io.open(d .. "play-status.tmp", "wb")

		if not f then
			return
		end

		local okw = f:write(text)
		local okc = f:close()

		-- 写、关、改名全成功才记「已写」；失败下次再试
		if okw and okc and swap_in(d .. "play-status.tmp", d .. "play-status.txt") then
			G.status_text = text
		else
			os.remove(d .. "play-status.tmp")
		end
	end

	-- ------------------------------------------------------------ 真训练场
	local function index_of(list, name)
		for i, v in ipairs(list or {}) do
			if v == name then
				return i
			end
		end
	end

	local function flat_index(getter, name)
		local ok, i = pcall(getter, name)

		return ok and type(i) == "number" and i > 0 and i or nil
	end

	-- 按设置拼 trial；不合游戏规矩（黑名单）返回 nil, 原因
	function G.build_trial(c)
		local P, D = ProvinggroundsSettings, DifficultySettings
		local enemy = index_of(D.enemy_lookup, c.race)
		local tod = index_of(D.time_of_day_lookup, c.tod)
		local di = tonumber(c.diff)
		local step = di and P.difficulty_steps[di]
		local terrain = tonumber(c.terrain)

		if not enemy or not tod or not step or not terrain then
			return nil, "bad_params"
		end

		local ci = flat_index(P.get_flat_sub_challenge_index_from_name, c.chal)
		local coi = flat_index(P.get_flat_sub_condition_index_from_name, c.pcond)
		local mi = flat_index(P.get_flat_sub_modifier_index_from_name, c.pmod)

		if not ci or not coi or not mi then
			return nil, "bad_mode"
		end

		-- 游戏自己的黑名单：难度 + 目标 + 装备规则 三份合起来，名字（含装备规则的大类名）在里面就不行
		local black = {}

		P.get_difficulty_black_list(step.value, black)

		for _, ch in ipairs(P.challenges) do
			for _, s in ipairs(ch.sub) do
				if s.name == c.chal then
					for _, b in ipairs(s.black_list or {}) do
						black[#black + 1] = b
					end
				end
			end
		end

		local cond_group

		for _, cg in ipairs(P.conditions) do
			for _, s in ipairs(cg.sub) do
				if s.name == c.pcond then
					cond_group = cg.name

					for _, b in ipairs(s.black_list or {}) do
						black[#black + 1] = b
					end
				end
			end
		end

		for _, b in ipairs(black) do
			if b == c.chal or b == c.pcond or b == c.pmod or b == cond_group then
				return nil, "blocked:" .. b
			end
		end

		local mtype = P.is_genocide_map(c.chal) and 4 or 3
		local seed = D.modulate_seed(tod - 1, (tod - 1) % 3, 5, 1, enemy - 1, mtype, step.value, math.floor(terrain) % 2147483647)
		local pg = P.modulate_seed_flat_indicies(ci - 1, coi - 1, mi - 1)
		local params = P.get_provinggrounds_params_flat(pg)

		local okn, display = pcall(P.get_localized_provinggrounds_name_from_seeds, seed, pg)

		return {
			unlocked = true,
			index = 1,
			type = params.sub_challenge,
			seed = seed,
			params = params,
			name = okn and display or "HellBox",
			provinggrounds_seed = pg,
			hellbox = c.trial,
			planet = {
				region = 0,
				name = "city_superearth",
				difficulty = step.value,
				enemy = enemy - 1,
				environment = 5,
				environment_variant = 1,
				shading_environment = (tod - 1) % 3,
				seed = seed
			}
		}
	end

	-- 2026-11-19：hellbox == "map" 是「选图」设为下一局（hellbox_start.lua）的，不归这里管（不清它、不当成自己的）；
	--   服务器训练场名单那一步两种都保护（any_ours）。
	local function ours(t)
		return type(t) == "table" and t.hellbox ~= nil and t.hellbox ~= "map"
	end

	local function any_ours(t)
		return type(t) == "table" and t.hellbox ~= nil
	end

	-- 去掉我们设的 trial，战役星球放回去
	local function disarm(ship)
		if ours(SaveManager:get("selected_trial")) then
			SaveManager:set("selected_trial", nil)
		end

		if ours(SaveManager:get("last_trial")) then
			SaveManager:set("last_trial", nil)
		end

		if G.saved_planet ~= nil and SaveManager:get("current_planet") == nil then
			SaveManager:set("current_planet", G.saved_planet)
		end

		G.saved_planet = nil

		if ship and G.training_ship == ship then
			ship.is_training = false
		end

		G.training_ship = nil
		G.armed = nil
	end

	-- 打完了：把 play.txt 里这个串去掉（HellBox 关着时也不会下次开游戏又设一遍）
	local function forget_trial(id)
		local d = dir()
		local f = d and io.open(d .. "play.txt", "rb")

		if not f then
			return
		end

		local text = f:read("*a") or ""

		f:close()

		local new, n = text:gsub("\ntrial=" .. id:gsub("%p", "%%%0") .. "\r?\n", "\ntrial=\n")

		if n == 0 then
			return
		end

		local w = io.open(d .. "play.tmp", "wb")

		if w then
			local okw = w:write(new)
			local okc = w:close()

			if not (okw and okc and swap_in(d .. "play.tmp", d .. "play.txt")) then
				os.remove(d .. "play.tmp")
			end
		end
	end

	local BUSY = { [2] = true, [3] = true, [4] = true } -- 简报 / 选装备 / 正在出发：这时不换

	local function trial_tick(name, state)
		local want = G.cfg.trial

		if want == "" then
			want = nil
		end

		if name == "menu" then
			if G.used then
				-- 打完回来了：恢复原样，这一次的串记成用过（HellBox 不点新的「设为下一局」就不会再设）
				G.done = G.used
				G.used = nil
				disarm(state)
				pcall(forget_trial, G.done)
			end

			if want and want == G.done then
				return { trial = want, state = "done" }
			end

			if not want then
				if G.armed then
					disarm(state)
				end

				-- 刚打完那一次：串已经从 play.txt 去掉了，照样报 done，让 HellBox 知道
				return { trial = G.done or "", state = G.done and "done" or "none" }
			end

			if not state.is_server then
				if G.armed then
					disarm(state)
				end

				return { trial = want, state = "not_host" }
			end

			if G.armed ~= want or G.armed_text ~= G.text then
				if BUSY[state.menu_state] then
					return { trial = want, state = G.armed and "armed" or "waiting", why = "busy" }
				end

				local trial, why = G.build_trial(G.cfg)

				if not trial then
					if G.armed then
						disarm(state)
					end

					return { trial = want, state = "bad", why = why }
				end

				if G.armed == nil then
					local cur = SaveManager:get("current_planet")

					-- 2026-11-19：「选图」设为下一局时星球已经被拿掉、存在它的 trial 里（hellbox_start.lua hb_planet），接过来
					local prev = SaveManager:get("selected_trial")

					if cur == nil and type(prev) == "table" and prev.hellbox == "map" then
						cur = prev.hb_planet
					end

					G.saved_planet = cur
				end

				SaveManager:set("selected_trial", trial)
				SaveManager:set("current_planet", nil)

				G.armed = want
				G.done = nil
				G.armed_text = G.text
				G.armed_pg = trial.provinggrounds_seed
				G.armed_seed = trial.seed
			end

			-- 换了别的星球 / 别的菜单把它清掉了：再放回去（只要还想要）
			local cur = SaveManager:get("selected_trial")

			if not ours(cur) then
				local trial = G.build_trial(G.cfg)

				if trial then
					SaveManager:set("selected_trial", trial)
					SaveManager:set("current_planet", nil)
				end
			end

			state.is_training = true
			G.training_ship = state

			return { trial = want, state = "armed" }
		end

		if (name == "mission_start" or name == "game") and G.armed then
			-- 出发了：是我们这一关就算用掉（出了飞船以后不再动存档）
			if state.mission_seed == G.armed_seed then
				G.used = G.armed
				G.armed = nil -- training_ship 留着：回飞船时 disarm 把它的训练标记撤掉
			end
		end

		if G.used then
			return { trial = G.used, state = "used" }
		end

		return { trial = want or "", state = want and "waiting" or "none", why = want and "not_ship" or nil }
	end

	-- ------------------------------------------------------------ 谁说了算：房主 / 客机（V0.97 第 ⑥ 步）
	local KEY = "hellbox_play"
	local GHOST = "ghost_town"
	local KNOWN_EVENTS = { drop = true, emp = true, marksman = true, super_boots = true, what_goes_around = true,
		get_ammo_from_hits_double_reload_time = true, sidearm_saber = true, boss_invasion = true, better_loadout = true,
		split = true } -- 2026-12-02 分头行动（分屏，camera_link.lua 读 G.split_on），跟随房主
	local NOTHING = { custom = false, cond = "", events = {}, env = "", drop_list = {} }
	local REPLAY_GHOST = { custom = true, cond = "", events = {}, env = GHOST, drop_list = {} }

	local function multi_on()
		local p8 = rawget(_G, "HellBox8P")

		return type(p8) == "table" and p8.on == true and not G.off
	end

	-- V1.20.0：自定义修正参数与 hellbox_play 联动辅助（收进单表避免增加顶层 local）
	local CMOD = {
		KEY = "hellbox_cmod",
		CARDS_KEY = "hellbox_cmod_cards",
		CODE_KEY = "hellbox_cmod_code",
		CODE_N_KEY = "hellbox_cmod_code_n",
		CODE_CHUNK_KEYS = {
			"hellbox_cmod_code_1",
			"hellbox_cmod_code_2",
			"hellbox_cmod_code_3",
			"hellbox_cmod_code_4"
		},
		CODE_CHUNK_SIZE = 1800,
		CODE_MAX_CHUNKS = 4,
		VIP_KEY = "hellbox_cmod_vip",
		JUGG_KEY = "hellbox_cmod_jugg",
		BOSS_HUD_KEY = "hellbox_boss_hud",
		BOSS_HUD_ICON = "icon_map_objective_boss_01",
		BOSS_HUD_ICON_FALLBACK = "icon_map_objective_exterminate_01",
		RACES = { "bugs", "cyborgs", "illuminates" },
		WEAPON_FILTER = {
			specialistweapon = "specialistweapon",
			arcrifle = "arcrifle",
			laserrifle = "laserrifle",
			melee = "melee",
			support = "support"
		}
	}

	-- 2026-12-04 批次 2：房间分享码分片（<=1800 走单键兼容老客机；1801..7200 走 2~4 片且单键置空；>7200 全空退回卡片同步）
	function CMOD.split_code(scode, now)
		local sz = CMOD.CODE_CHUNK_SIZE
		local max_n = CMOD.CODE_MAX_CHUNKS
		local chunks = { "", "", "", "" }
		local ccode, cn = "", ""

		if type(scode) ~= "string" or scode == "" then
			-- 空码：单键与分片全空
		elseif #scode <= sz then
			ccode = scode
		elseif #scode <= sz * max_n then
			local n = math.ceil(#scode / sz)

			cn = tostring(n)

			for i = 1, n do
				chunks[i] = scode:sub((i - 1) * sz + 1, i * sz)
			end
		else
			local t = tonumber(now) or 0

			if CMOD._over_log_len ~= #scode or t >= (CMOD._over_log_at or 0) then
				CMOD._over_log_len = #scode
				CMOD._over_log_at = t + 60

				local log_fn = rawget(_G, "HellBoxLog")

				if type(log_fn) == "function" then
					pcall(log_fn, "play", string.format("同步分享码超长（%d > %d），分片键已置空，客机将退回卡片同步", #scode, sz * max_n), "WARN")
				end
			end
		end

		local sig = ccode .. "\0" .. cn .. "\0" .. chunks[1] .. "\0" .. chunks[2] .. "\0" .. chunks[3] .. "\0" .. chunks[4]

		return ccode, cn, chunks, sig
	end

	function CMOD.read_code(lobby, read_fn)
		local single = read_fn(lobby, CMOD.CODE_KEY)

		if type(single) == "string" and single ~= "" then
			return single
		end

		local cn_s = read_fn(lobby, CMOD.CODE_N_KEY)
		local n = tonumber(cn_s)

		if not n or n < 2 or n > CMOD.CODE_MAX_CHUNKS or n ~= math.floor(n) then
			return ""
		end

		local parts = {}

		for i = 1, n do
			local seg = read_fn(lobby, CMOD.CODE_CHUNK_KEYS[i])

			if type(seg) ~= "string" or seg == "" then
				return ""
			end

			parts[i] = seg
		end

		return table.concat(parts)
	end

	function CMOD.hash(s)
		if type(s) ~= "string" or s == "" then
			return ""
		end

		local h1, h2 = 5381, 0

		for i = 1, #s do
			local b = string.byte(s, i)

			h1 = (h1 * 33 + b) % 4294967296
			h2 = (h2 * 65599 + b) % 4294967296
		end

		return string.format("%08x%08x", h1, h2)
	end

	function CMOD.boss_host_ok()
		return multi_on() or G.role == "none"
	end

	CMOD.RACE_PKGS = {
		bugs = "resource_packages/race_bugs",
		cyborgs = "resource_packages/race_cyborgs",
		illuminates = "resource_packages/race_illuminates"
	}

	CMOD.MIX_RACE_SETS = {
		all = { "bugs", "cyborgs", "illuminates" },
		bugs = { "bugs" },
		cyborgs = { "cyborgs" },
		illuminates = { "illuminates" },
		bugs_cyborgs = { "bugs", "cyborgs" },
		bugs_illuminates = { "bugs", "illuminates" },
		cyborgs_illuminates = { "cyborgs", "illuminates" }
	}

	function CMOD.resolve_mix_races(home_race, opt)
		local list = CMOD.MIX_RACE_SETS[tostring(opt or "all")] or CMOD.MIX_RACE_SETS.all
		local out = {}

		for i = 1, #list do
			local r = list[i]

			if r ~= home_race and CMOD.RACE_PKGS[r] then
				out[#out + 1] = r
			end
		end

		return out
	end

	function CMOD.needs_mix_races()
		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) ~= "table" or type(cm.param_on) ~= "function" then
			return nil
		end

		if not cm.param_on("mix_race_on") then
			return nil
		end

		local opt = type(cm.param) == "function" and tostring(cm.param("mix_races", "all")) or "all"

		if not CMOD.MIX_RACE_SETS[opt] then
			opt = "all"
		end

		return opt
	end

	function CMOD.resolve_boss_race(gl, race_opt)
		if race_opt == "bugs" or race_opt == "cyborgs" or race_opt == "illuminates" then
			return race_opt
		end

		if race_opt == "random" then
			local seed = math.abs(math.floor(tonumber(type(gl) == "table" and gl.seed) or 0))

			return CMOD.RACES[(seed % 3) + 1]
		end

		return type(gl) == "table" and gl.enemy or nil
	end

	-- 解析本局需要加载的 Boss 阵营列表（支持单 Boss、planet_only 仅本星、all_mix 三族全混、以及开三族混编时默认按混编阵营随机轮换）
	function CMOD.resolve_boss_races(gl, race_opt, mix_opt)
		local home = type(gl) == "table" and gl.enemy or nil

		if race_opt == "all_mix" then
			return { "bugs", "cyborgs", "illuminates" }
		end

		if race_opt == "bugs" or race_opt == "cyborgs" or race_opt == "illuminates" then
			return { race_opt }
		end

		if race_opt == "random" then
			local r = CMOD.resolve_boss_race(gl, "random")

			return r and { r } or {}
		end

		if race_opt == "planet_only" then
			if home == "bugs" or home == "cyborgs" or home == "illuminates" then
				return { home }
			end

			return {}
		end

		local want_mix = (race_opt == "mix")
			or ((race_opt == nil or race_opt == "" or race_opt == "match")
				and type(mix_opt) == "string" and CMOD.MIX_RACE_SETS[mix_opt] ~= nil)

		if want_mix then
			local list = CMOD.MIX_RACE_SETS[tostring(mix_opt or "all")] or CMOD.MIX_RACE_SETS.all
			local seen = {}
			local out = {}

			if home == "bugs" or home == "cyborgs" or home == "illuminates" then
				seen[home] = true
				out[#out + 1] = home
			end

			for i = 1, #list do
				local r = list[i]

				if not seen[r] then
					seen[r] = true
					out[#out + 1] = r
				end
			end

			if #out > 0 then
				return out
			end
		end

		if home == "bugs" or home == "cyborgs" or home == "illuminates" then
			return { home }
		end

		return {}
	end

	function CMOD.needs_boss_pkg()
		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) ~= "table" or type(cm.param_on) ~= "function" then
			return false, false
		end

		if cm.param_on("boss_on") then
			return true, false
		end

		if type(cm.param) == "function" then
			if tostring(cm.param("garrison_mode", "off")) ~= "off" and tostring(cm.param("garrison_style", "mixed")) == "boss" then
				return true, true
			end

			if cm.param_on("vip_mode") and tostring(cm.param("vip_on_death", "wipe")) == "boss" then
				return true, true
			end
		end

		for _, r in ipairs(type(cm.rules) == "table" and cm.rules or {}) do
			if type(r) == "table" and r.action == "spawn_boss" then
				return true, true
			end
		end

		return false, false
	end

	function CMOD.overlay(base)
		local s = {
			custom = base.custom == true,
			cond = base.cond or "",
			env = base.env or "",
			events = {},
			drop_list = {},
			boss_min_diff = base.boss_min_diff,
			boss_race = base.boss_race,
			boss_on_demand = base.boss_on_demand,
			mix_races = base.mix_races,
			_cmod_overlaid = true
		}

		for k, v in pairs(base.events or {}) do
			s.events[k] = v
		end

		for i, v in ipairs(base.drop_list or {}) do
			s.drop_list[i] = v
		end

		if not s.custom then
			s.env = ""
		end

		local cm = rawget(_G, "CustomModifiersMod")

		if G.role ~= "guest" and type(cm) == "table" then
			if type(cm.overlay_events) == "function" then
				local ok, ne, nenv, ncond = pcall(cm.overlay_events, s.events, s.env, s.cond)

				if ok and type(ne) == "table" then
					s.events, s.env, s.cond = ne, nenv or s.env, ncond or s.cond
				end
			end

			local mix_opt = CMOD.needs_mix_races()

			if mix_opt and CMOD.boss_host_ok() then
				s.mix_races = mix_opt
			end

			local need_boss, on_demand = CMOD.needs_boss_pkg()

			if need_boss and CMOD.boss_host_ok() then
				local already_boss = base.custom == true and type(base.events) == "table" and base.events.boss_invasion == true

				s.events.boss_invasion = true

				local bp = type(cm.boss_params) == "function" and cm.boss_params() or nil

				if type(bp) == "table" then
					s.boss_min_diff = bp.min_diff
					if (bp.race == nil or bp.race == "" or bp.race == "match") and mix_opt then
						s.boss_race = "mix"
					else
						s.boss_race = bp.race
					end
					s.boss_on_demand = false
				elseif on_demand and not already_boss then
					s.boss_min_diff = 1
					s.boss_on_demand = true
					if mix_opt then
						s.boss_race = "mix"
					end
				end
			end

			if next(s.events) ~= nil or s.env ~= "" or s.cond ~= "" or (type(s.mix_races) == "string" and s.mix_races ~= "") then
				s.custom = true
			end
		end

		return s
	end

	-- 回放期间（netplay.lua 置 HellBoxNetPlayState.active = true）不套本地玩法 / 鬼城：
	-- 按录像那局本身是不是 HellBox 鬼城来显示（旧录像无标记 = 不套鬼城；原版试炼场鬼城由 provinggrounds_seed 自己生效）。
	local function is_replaying()
		local np = rawget(_G, "HellBoxNetPlayState")

		return type(np) == "table" and np.active == true
	end

	local function replay_ghost()
		local np = rawget(_G, "HellBoxNetPlayState")
		local nrec = type(np) == "table" and np.nrec or nil
		local hdr = type(nrec) == "table" and nrec.header or nil

		return type(hdr) == "table" and hdr.is_hb_ghost == true
	end

	-- 下一关打算用的设置：客机 = 房主房间数据里的（跟随开着时）或什么都没有；别的情况 = 自己的 play.txt
	-- 2026-11-25 用户定：HellBox 关了（hellbox_alive.lua，tick 里记成 G.off）= 玩法全部按原版，马上生效（不等下一关）：
	--   live() / eff() 都给 NOTHING，事件、随机掉落、EMP、换弹惊喜、装了才有的那几个都停，当房主时广播「没开」；
	--   已经生成的鬼城地图、已经换上的军刀不倒回。HellBox 再打开就照原来的（这一关定下的 G.frozen 还在）。
	local function live()
		if G.off then
			return NOTHING
		end

		if is_replaying() then
			return replay_ghost() and REPLAY_GHOST or NOTHING
		end

		if G.eff then
			return G.eff
		end

		-- 批次 0d：这一局中途换我当房主，照留着的老房主玩法（回飞船清掉）
		if G.role == "host" and G.inherit_on and type(G.inherit_play) == "table" then
			return G.inherit_play
		end

		return CMOD.overlay(G.cfg)
	end

	-- 这一关实际用的设置（V0.97 用户定：HellBox 版的设置一律「下一关生效」）：生成地图（GeneratedLevel.spawn_levels）时把当时的
	-- live() 抄一份定下来（G.frozen），整关不变——房主 / 自己中途改设置、客机中途切「跟随 / 照原版」都等下一关；关卡一没了
	-- （tick 看到当前 state 的 generated_level 不是它）就清掉。关卡里的每个地方（随机掉落 / EMP / 换弹惊喜 / 四个装了才有的 / 鬼城 /
	-- 给客机广播）都读这一份，没有这一份（飞船、或别的原因没走到 spawn_levels）时才读 live()。
	local function snapshot(c, gl)
		local src = (G.role ~= "guest" and not c._cmod_overlaid) and CMOD.overlay(c) or c
		local s = {
			custom = src.custom == true,
			cond = src.cond or "",
			env = src.env or "",
			events = {},
			drop_list = {},
			boss_min_diff = src.boss_min_diff,
			boss_race = src.boss_race,
			boss_on_demand = src.boss_on_demand,
			mix_races = src.mix_races,
			lights = src.lights, -- 批次 0d：客机定下的这一关带着房主的鬼城灯（换我当房主时照它广播）
			gl = gl
		}

		for k, v in pairs(src.events or {}) do
			s.events[k] = v
		end

		for i, v in ipairs(src.drop_list or {}) do
			s.drop_list[i] = v
		end

		if not s.custom then
			s.env = ""
		end

		return s
	end

	local function eff()
		if G.off then
			return NOTHING
		end

		return G.frozen or live()
	end

	local function lobby_now()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) == "table" and lobby.lobby and lobby.is_valid and lobby:is_valid() then
			return lobby
		end

		return nil
	end

	local function lobby_api(lobby)
		local api = (lobby.backend_type == "STEAM" and rawget(_G, "SteamLobby"))
			or (lobby.backend_type == "LAN" and rawget(_G, "LanLobby")) or nil

		return type(api) == "table" and api or nil
	end

	-- 读房间数据一个键：返回 值（字符串，空 = nil）, 出错原因（nil = 没出错）
	local function lobby_read(lobby, key)
		local api = lobby_api(lobby)

		if not api or type(api.data) ~= "function" then
			return nil, "missing"
		end

		local ok, v = pcall(api.data, lobby.lobby, key)

		if not ok then
			return nil, "err:" .. tostring(v)
		end

		if type(v) ~= "string" or v:match("^%s*$") then
			return nil
		end

		return v
	end

	local function split_bar(text)
		local p = {}

		for part in (text .. "|"):gmatch("([^|]*)|") do
			p[#p + 1] = part
		end

		return p
	end

	-- 房间数据串 → 设置表；不是我们的格式返回 nil。只认认识的名字（别的丢掉，不会坏）
	local function parse_play(text)
		if type(text) ~= "string" or text:sub(1, 2) ~= "1|" then
			return nil
		end

		local p = split_bar(text)
		local events = {}

		for name in (p[4] or ""):gmatch("[^,%s]+") do
			if KNOWN_EVENTS[name] then
				events[name] = true
			end
		end

		-- 第 6 段（2026-12-02 起）：鬼城三盏灯「探照灯,信标,车灯」的亮度百分比，0 = 关；旧版房主没有这段 = 按默认
		local lights

		do
			local a, b, c = (p[6] or ""):match("^(%d+),(%d+),(%d+)$")

			if a then
				lights = { tonumber(a), tonumber(b), tonumber(c) }
			end
		end

		local out = {
			custom = p[2] == "1",
			cond = p[3] == "reload_surprise" and p[3] or "",
			events = events,
			env = p[5] == GHOST and GHOST or "",
			drop_list = {},
			lights = lights
		}

		for i = 7, #p do
			local seg = p[i]

			if type(seg) == "string" and seg ~= "" then
				local md, br = seg:match("^b=(%d+):([%w_]*)$")

				if md then
					out.boss_min_diff = tonumber(md)
					out.boss_race = (br == "bugs" or br == "cyborgs" or br == "illuminates" or br == "random" or br == "all_mix" or br == "mix" or br == "planet_only") and br or "match"
				else
					local mr = seg:match("^mr=([%w_]+)$")

					if mr and CMOD.MIX_RACE_SETS[mr] then
						out.mix_races = mr
					end
				end
			end
		end

		return out
	end

	-- 2026-12-02 用户定：鬼城三盏灯（无人机探照灯 / 战备信标更亮 / 载具车灯）跟随房主，客机不能自己选；默认 80% / 30% / 100%。
	-- 房主 / 一个人：读自己的 hop.txt（HellBoxHop.config）；客机：读房主房间数据第 6 段。
	local LIGHT_KEYS = {
		{ "drone_light", "drone_light_percent", 80, "ghost_drone_light", "ghost_drone_pct" },
		{ "beacon_light", "beacon_light_percent", 30, "ghost_beacon_light", "ghost_beacon_pct" },
		{ "vehicle_light", "vehicle_light_percent", 100, "ghost_veh_light", "ghost_veh_pct" }
	}

	local function own_lights()
		local hop = rawget(_G, "HellBoxHop")
		local c = type(hop) == "table" and type(hop.config) == "table" and hop.config or {}
		local cm = rawget(_G, "CustomModifiersMod")
		local cmods = type(cm) == "table" and type(cm.mods) == "table" and cm.mods or nil
		local out = {}

		for i, k in ipairs(LIGHT_KEYS) do
			local cm_on = cmods and cmods[k[4]]
			local cm_pct = cmods and cmods[k[5]]

			if cm_on == false then
				out[i] = 0
			elseif cm_pct ~= nil then
				local p = tonumber(cm_pct) or k[3]

				out[i] = math.max(10, math.min(100, math.floor(p)))
			elseif c[k[1]] == "0" then
				out[i] = 0
			else
				local p = tonumber(c[k[2]]) or k[3]

				out[i] = math.max(10, math.min(100, math.floor(p)))
			end
		end

		return out
	end

	local function lights_string()
		local l = own_lights()

		return l[1] .. "," .. l[2] .. "," .. l[3]
	end

	local function play_string(c, env_now)
		local names = {}
		local has_boss = false

		for name in pairs(c.events or {}) do
			if KNOWN_EVENTS[name] and (name ~= "boss_invasion" or multi_on()) then
				names[#names + 1] = name

				if name == "boss_invasion" then
					has_boss = true
				end
			end
		end

		table.sort(names)

		if not c.custom then
			return "1|0|||"
		end

		-- 批次 0d：沿用老房主的玩法时（c 是房主广播解出来的，带 lights）照老房主的鬼城灯广播
		local lstr = lights_string()

		if type(c.lights) == "table" and tonumber(c.lights[1]) and tonumber(c.lights[2]) and tonumber(c.lights[3]) then
			lstr = string.format("%d,%d,%d", tonumber(c.lights[1]), tonumber(c.lights[2]), tonumber(c.lights[3]))
		end

		local fields = { "1", "1", c.cond == "reload_surprise" and c.cond or "", table.concat(names, ","),
			env_now == GHOST and GHOST or "", lstr }

		if has_boss then
			local md = tonumber(c.boss_min_diff)
			local br = type(c.boss_race) == "string" and c.boss_race or "match"

			if (md and md ~= 12) or (br ~= "" and br ~= "match") then
				fields[#fields + 1] = string.format("b=%d:%s", md or 12, br)
			end
		end

		if multi_on() and type(c.mix_races) == "string" and CMOD.MIX_RACE_SETS[c.mix_races] then
			fields[#fields + 1] = "mr=" .. c.mix_races
		end

		return table.concat(fields, "|")
	end

	-- 看一眼自己是房主还是客机，算出现在管用的设置；name / state 给了就顺便当房主时发布（没给 = 只读，进关生成地图前用）
	function G.refresh_role(name, state)
		if is_replaying() then
			return
		end

		local lobby = lobby_now()
		local ok_host, is_host = false, false

		if lobby then
			ok_host, is_host = pcall(lobby.is_host, lobby)
		end

		if not lobby or not ok_host then
			G.inherit_on, G.inherit_play = false, nil
			G.host_mix_races = nil
			G.host_boss_on, G.host_boss_race, G.host_boss_min_diff, G.host_boss_hud = false, nil, nil, nil
			G.published_boss_hud, G.boss_hud_pub_at = nil, nil
			G.role, G.eff, G.host_state, G.host_raw, G.host_cmod_cards, G.host_cmod_code, G.host_vip_idx, G.host_jugg_idx, G.host_name, G.published, G.published_cmod_cards, G.published_cmod_code, G.published_vip_idx, G.published_jugg_idx = "none", nil, nil, nil, "", "", nil, nil, "", nil, nil, nil, nil, nil

			return
		end

		if is_host then
			G.host_mix_races = nil
			G.host_boss_on, G.host_boss_race, G.host_boss_min_diff, G.host_boss_hud = false, nil, nil, nil
			G.role, G.eff, G.host_state, G.host_raw, G.host_cmod_hash, G.host_cmod_cards, G.host_cmod_code, G.host_vip_idx, G.host_jugg_idx, G.host_name = "host", nil, nil, nil, "", "", "", nil, nil, ""

			-- 批次 0d：这一局中途换我当房主 → 沿用留着的老房主玩法；不是（回飞船 / 本来就是房主）→ 清掉
			local gate_i = rawget(_G, "HellBoxRoomGate")
			local inh = false

			if type(G.inherit_play) == "table" and type(gate_i) == "table" and type(gate_i.inherit_round) == "function" then
				local ok_i, yes_i = pcall(gate_i.inherit_round)

				inh = ok_i and yes_i == true
			end

			if inh ~= (G.inherit_on == true) then
				log(inh and "这一局换我当房主：玩法沿用原房主的，回飞船再换成我的" or "回到飞船：玩法换成我自己的设置")
			end

			G.inherit_on = inh

			if not inh and type(G.inherit_play) == "table" then
				-- 回到飞船（不在一局里）才清掉；换房主刚发生、还没认出来的那一下不清
				local ok_r, in_round = false, false

				if type(gate_i) == "table" and type(gate_i.in_round) == "function" then
					ok_r, in_round = pcall(gate_i.in_round)
				end

				if not (ok_r and in_round == true) then
					G.inherit_play = nil
				end
			end

			if name then
				local c = live()
				local env_now = c.env

				-- 在一关里：广播的是这一关实际在用的（含环境、事件）：房主中途关了总开关 / 改了设置，迟加入的客机读到的还是这一关的；
				-- 回到飞船（G.frozen 清掉）才按房主最新设置广播
				if name == "game" and type(state) == "table" and type(state.generated_level) == "table" then
					env_now = rawget(state.generated_level, "_hb_ghost") and GHOST or ""

					if G.frozen and G.frozen.gl == state.generated_level then
						c = G.frozen
					end
				end

				if G.off then
					c = NOTHING
				end

				local text = play_string(c, env_now)
				local cm = rawget(_G, "CustomModifiersMod")
				local scode = (not G.off and type(cm) == "table" and type(cm.sync_code) == "string") and cm.sync_code or ""
				local chash = CMOD.hash(scode)
				local ccards = (not G.off and type(cm) == "table" and type(cm.cards_str) == "string") and cm.cards_str or ""
				local now = Application.time_since_launch()

				local ccode, cn, chunks, ccode_sig = CMOD.split_code(scode, now)
				local vip_active = not G.off and type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("vip_mode") == true
				local vip_s = (vip_active and tonumber(cm.vip_slot_idx)) and tostring(math.floor(tonumber(cm.vip_slot_idx))) or ""
				local jugg_active = not G.off and type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("juggernaut_mode") == true
				local jugg_s = (jugg_active and tonumber(cm.jugg_slot_idx)) and tostring(math.floor(tonumber(cm.jugg_slot_idx))) or ""

				if text ~= G.published or chash ~= G.published_cmod or ccards ~= G.published_cmod_cards or ccode_sig ~= G.published_cmod_code or vip_s ~= G.published_vip_idx or jugg_s ~= G.published_jugg_idx or now >= (G.pub_at or 0) then
					local api = lobby_api(lobby)

					if api and type(api.set_data) == "function" then
						pcall(api.set_data, lobby.lobby, KEY, text)
						pcall(api.set_data, lobby.lobby, CMOD.KEY, chash)
						pcall(api.set_data, lobby.lobby, CMOD.CARDS_KEY, ccards)
						pcall(api.set_data, lobby.lobby, CMOD.CODE_KEY, ccode)
						pcall(api.set_data, lobby.lobby, CMOD.CODE_N_KEY, cn)

						for i = 1, CMOD.CODE_MAX_CHUNKS do
							pcall(api.set_data, lobby.lobby, CMOD.CODE_CHUNK_KEYS[i], chunks[i])
						end

						pcall(api.set_data, lobby.lobby, CMOD.VIP_KEY, vip_s)
						pcall(api.set_data, lobby.lobby, CMOD.JUGG_KEY, jugg_s)
					end

					G.published = text
					G.published_cmod = chash
					G.published_cmod_cards = ccards
					G.published_cmod_code = ccode_sig
					G.published_vip_idx = vip_s
					G.published_jugg_idx = jugg_s
					G.pub_at = now + 30
				end

				-- Boss 入侵进度独立同步键（仅变化且满节流或 Boss 刚刷新/离局时单键更新，不重复广播大串）
				local boss_hud_s = (not G.off and name == "game" and type(CMOD.boss_hud_encode) == "function")
					and CMOD.boss_hud_encode() or ""

				if boss_hud_s ~= G.published_boss_hud then
					local force_pub = (boss_hud_s == "")
						or (G.published_boss_hud == nil or G.published_boss_hud == "")
						or (type(CMOD.boss_hud_wave_changed) == "function" and CMOD.boss_hud_wave_changed(boss_hud_s, G.published_boss_hud))

					if force_pub or now >= (G.boss_hud_pub_at or 0) then
						local api = lobby_api(lobby)

						if api and type(api.set_data) == "function" then
							pcall(api.set_data, lobby.lobby, CMOD.BOSS_HUD_KEY, boss_hud_s)
						end

						G.published_boss_hud = boss_hud_s
						G.boss_hud_pub_at = now + 1.0
					end
				end
			end

			return
		end

		G.published_boss_hud, G.boss_hud_pub_at = nil, nil
		G.role, G.published, G.published_cmod, G.published_cmod_cards, G.published_cmod_code, G.published_vip_idx, G.published_jugg_idx = "guest", nil, nil, nil, nil, nil, nil
		G.inherit_on = false

		local raw, why = lobby_read(lobby, KEY)
		local parsed = raw and parse_play(raw)
		local ch, _ = lobby_read(lobby, CMOD.KEY)
		local cc, _ = lobby_read(lobby, CMOD.CARDS_KEY)
		local ccode_in = CMOD.read_code(lobby, lobby_read)
		local vip_in, _ = lobby_read(lobby, CMOD.VIP_KEY)
		local jugg_in, _ = lobby_read(lobby, CMOD.JUGG_KEY)
		local boss_hud_in, _ = lobby_read(lobby, CMOD.BOSS_HUD_KEY)
		local rn, _ = lobby_read(lobby, "name")

		if type(rn) ~= "string" or rn == "" then
			local nc = rawget(_G, "HellBoxNetConflict")

			rn = type(nc) == "table" and type(nc.host_name) == "string" and nc.host_name or ""
		end

		G.host_raw = raw or ""
		G.host_cmod_hash = type(ch) == "string" and ch or ""
		G.host_cmod_cards = type(cc) == "string" and cc or ""
		G.host_cmod_code = type(ccode_in) == "string" and ccode_in or ""
		G.host_vip_idx = tonumber(vip_in)
		G.host_jugg_idx = tonumber(jugg_in)
		G.host_name = tostring(rn or ""):gsub("[\r\n]+", " "):match("^%s*(.-)%s*$") or ""

		if why then
			G.host_state = "err"
		elseif parsed then
			G.host_state = "ok"
		else
			-- 没有 hellbox_play：V0.96 房主（有 hellbox 键）还是根本没装 HellBox
			local hb, why2 = lobby_read(lobby, "hellbox")

			G.host_state = why2 and "err" or (hb and "old" or "none")
		end

		local gate = rawget(_G, "HellBoxRoomGate")
		local plain = false

		if type(gate) == "table" and type(gate.plain_guest) == "function" then
			local ok_p, yes = pcall(gate.plain_guest)

			plain = ok_p and yes == true
		end

		if plain then
			-- 2026-12-04：普通房间（房主没装 / 关了 HellBox）马上按原版，这一关定下的也不再沿用（和本机关 HellBox 一样）
			G.eff = NOTHING
			G.frozen = nil
			G.inherit_play = nil
			G.host_mix_races = nil
			G.host_boss_on, G.host_boss_race, G.host_boss_min_diff, G.host_boss_hud = false, nil, nil, nil
		else
			-- 客机无论是否勾选「跟随玩法」，只要房主开启了三族混编或 Boss 入侵，都必须预加载对应资源包防缺包闪退
			G.host_mix_races = (type(parsed) == "table" and type(parsed.mix_races) == "string" and CMOD.MIX_RACE_SETS[parsed.mix_races]) and parsed.mix_races or nil
			G.host_boss_on = type(parsed) == "table" and parsed.custom == true and type(parsed.events) == "table" and parsed.events.boss_invasion == true
			G.host_boss_race = type(parsed) == "table" and parsed.boss_race or nil
			G.host_boss_min_diff = type(parsed) == "table" and parsed.boss_min_diff or nil
			G.host_boss_hud = (type(boss_hud_in) == "string" and boss_hud_in ~= "") and boss_hud_in or nil

			if G.cfg.follow ~= false and parsed then
				G.eff = parsed
				G.inherit_play = parsed -- 批次 0d：留一份，换我当房主时这一局照它走
			else
				G.eff = NOTHING
				-- 读不到房主的串（换房主那一下）时留着上一份；客机自己选了不跟随时不留
				if G.cfg.follow == false then
					G.inherit_play = nil
				end
			end
		end
	end

	-- ------------------------------------------------------------ 自定义（HellBox 版）
	local EMP_RACES = { bugs = true, cyborgs = true }
	local DROP_BAN = { stratagem_reinforce = true, stratagem_emergency_beacon = true }

	local function players_avatars(state)
		local out = {}

		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) then
				local hs = EntityAux.state(unit, "health")

				if not hs or not hs.is_dead then
					out[#out + 1] = unit
				end
			end
		end

		return out
	end

	-- clean = 同一关里换 / 关事件：EMP 的球要收起来，不然那一片一直叫不了战备（manager 自己的 destroy 不管它）。
	-- 关卡已经结束（换了 state）时不碰旧关卡里的东西，只把引用丢掉。
	local function stop_events(clean)
		local m = G.mgr

		if m then
			if clean and m.triggerbox and Unit.alive(m.triggerbox) then
				pcall(EntityAux.queue_command_master, m.triggerbox, "stratagems_disabled_area", "disable")
				pcall(function()
					m.entity_spawner:despawn_entity(m.triggerbox)
				end)
			end

			pcall(m.destroy, m)
		end

		G.mgr = nil
		G.mgr_state = nil
		G.mgr_event = nil
	end

	local function host_custom(state)
		local c = eff()

		return c.custom and c.events and state.is_server and not state.provinggrounds_seed
	end

	local function event_wanted(state)
		if not host_custom(state) or not eff().events.emp then
			return nil
		end

		local race = state.generated_level and state.generated_level.enemy

		return EMP_RACES[race] and "emp" or nil
	end

	-- 随机掉落：核对过的战备名单（不认识的、DROP_BAN 的去掉；旧的红色轰炸 / 蓝色支援换成整类；支持自选战备列表并严格按房主解锁/等级过滤）
	local function drop_names()
		local c, out, seen = eff(), {}, {}
		local cm = rawget(_G, "CustomModifiersMod")
		local cm_drop = type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("drop_on")
		local cm_pool = cm_drop and tostring(cm.param("drop_pool", "red")) or ""
		local cm_custom = cm_drop and tostring(cm.param("drop_strats", "") or "") or ""
		local sig = (cm_drop and "1" or "0") .. "|" .. cm_pool .. "|" .. cm_custom

		if c.drop_names and c.drop_names_sig == sig then
			return c.drop_names
		end

		-- 2026-11-19 发行抢先版 用户定：只掉房主自己解锁了的（profile_tool.lua 的 strat_on：等级 / DLC / 奖励 / 开局就带）；
		--   没解锁的勾上了也不掉。拿不到存档（strat_on 返回 nil）时这次不记下名单，下次再核对。
		local pt = rawget(_G, "ProfileToolMod")
		local strat_on = type(pt) == "table" and type(pt.strat_on) == "function" and pt.strat_on or nil
		local unsure = false

		local function unlocked(name)
			if not strat_on then
				return true
			end

			local ok, yes = pcall(strat_on, name)

			if not ok or yes == nil then
				unsure = true

				return false
			end

			return yes
		end

		local function add(name)
			if type(name) == "string" and not seen[name] and not DROP_BAN[name] and unlocked(name) then
				local ok, item = pcall(LoadoutSettings.get_item, "stratagems", name)

				if ok and type(item) == "table" then
					seen[name] = true
					out[#out + 1] = name
				end
			end
		end

		local pgc = rawget(_G, "ProvinggroundsConditions")

		if c.events and c.events.drop then
			-- V1.20.0+：自定义修正参数开启 drop_on 时优先使用自选战备列表（drop_pool == "custom" 或 drop_strats 非空），
			-- 否则按 drop_pool 填充默认掉落池；仅当 play.txt 自身也开了 drop 时才叠加旧 drop_list
			if not cm_drop or (type(G.cfg) == "table" and type(G.cfg.events) == "table" and G.cfg.events.drop) then
				for _, name in ipairs(c.drop_list or {}) do
					add(name)
				end
			end

			if cm_drop then
				if cm_pool == "custom" or cm_custom ~= "" then
					for name in cm_custom:gmatch("[^,%s]+") do
						add(name)
					end
				elseif pgc then
					local pool = cm_pool
					if pool == "red" or pool == "mixed" then
						for _, name in ipairs(pgc.get_all_stratagems_by_subtypes("strike") or {}) do add(name) end
					end
					if pool == "blue" or pool == "mixed" then
						for _, name in ipairs(pgc.get_all_stratagems_by_subtypes("support", "support_weapon") or {}) do add(name) end
					end
					if pool == "green" or pool == "mixed" then
						for _, name in ipairs(pgc.get_all_stratagems_by_subtypes("defensive") or {}) do add(name) end
					end
				end
			end
		end

		if c.events and c.events.orbital_bombardments and pgc then
			for _, name in ipairs(pgc.get_all_stratagems_by_subtypes("strike")) do
				add(name)
			end
		end

		if c.events and c.events.orbital_support and pgc then
			for _, name in ipairs(pgc.get_all_stratagems_by_subtypes("support", "support_weapon")) do
				add(name)
			end
		end

		if not unsure then
			c.drop_names = out  -- 记在这份设置上（play.txt 重读 / data-live 热更新 / 下一关换了一份设置就自然重核对）
			c.drop_names_sig = sig
		end

		return out
	end

	-- 2026-11-26 用户：「随机掉落战备为什么默认按照一级而不是房主的算了呢」。原版试炼场的掉落（provinggrounds_modifiers_manager
	--   spawn_stratagem，这里照它写的）不带升级，战略配备组件就当 0 级（没升级的基础版）。现在带上房主（掉落是房主生成的）
	--   自己存档里这个战备的升级（item_upgrades，军械库升级写的那份，出发选装备也读它）；拿不到就 0 级，和以前一样。
	--   客机那边照原版：激活时 rpc_activate_stratagem 带着升级值发过去。
	local function host_upgrade(name)
		local ok, value = pcall(function()
			local uid = UserManager:get_user_id(GameSettings.get_main_pad_number())
			local ups = SaveManager:user_get("item_upgrades", uid)

			return type(ups) == "table" and ups[name] or 0
		end)

		return ok and type(value) == "number" and value or 0
	end

	local function spawn_drop(state, name, pos, extra)
		local sid = LoadoutSettings.get_item_id_by_name("stratagems", name)

		if type(sid) ~= "number" or sid <= 0 then
			return false
		end

		local data = {
			has_been_thrown = true,
			stratagem_id = sid,
			upgrade_value = host_upgrade(name),
			extra_activation_time = extra
		}
		local unit = state.entity_spawner:spawn_entity("gameobjects/flare_01", pos, Quaternion.identity(), nil, data)

		EntityAux.queue_command_master(unit, "stratagem", "set_thrown_direction", Vector3Aux.box({}, Vector3(0, 0, 0)))

		return true
	end

	local GROUND_FROM_Z = 100 -- 【源码】lua__managers__spawn_manager.lua:409（从 z=100 往下做实地射线检测）
	local GROUND_RAY_LEN = 500 -- 【源码】lua__managers__spawn_manager.lua:407（射线长度 500）
	local GROUND_MIN = -0.2 -- 【源码】lua__managers__spawn_manager.lua:34,80（实地高度下界，开区间）
	local GROUND_MAX = 1 -- 【源码】lua__managers__spawn_manager.lua:34,80（实地高度上界，开区间）
	local DROP_TRIES = 8 -- 【暂定】每次随机掉落一次在圆环内采样的候选点数
	local DROP_LIFT = 0.5 -- 【暂定】生成在实地上方的高度偏移（米），避免嵌进斜坡
	local DROP_NO_GROUND_LOG_STEP = 20 -- 【暂定】找不到实地时，每关第 1 次及之后每满 20 次记一条日志

	local function drop_ground(pw, p)
		if not pw or not p then
			return nil
		end

		local ok, hit, pos = pcall(PhysicsWorld.immediate_raycast, pw, Vector3(p.x, p.y, GROUND_FROM_Z), Vector3(0, 0, -1),
			GROUND_RAY_LEN, "closest", "collision_filter", "spawn_check")

		if ok and hit and pos and type(pos.z) == "number" and pos.z > GROUND_MIN and pos.z < GROUND_MAX then
			return pos.z
		end

		return nil
	end

	local function drop_update(state, dt)
		local names = host_custom(state) and drop_names() or nil

		if not names or #names == 0 then
			G.drop_state, G.drop_timer, G.drop_no_ground = nil, nil, nil

			return
		end

		if G.drop_state ~= state or not G.drop_timer then
			if G.drop_state ~= state then
				G.drop_no_ground = 0
			end

			G.drop_state, G.drop_timer = state, 15
		end

		G.drop_timer = G.drop_timer - dt

		if G.drop_timer > 0 then
			return
		end

		G.drop_timer = 1  -- 这次落不成（没人活着、找不到落点）：1 秒后再试

		local units = players_avatars(state)

		if #units == 0 then
			return
		end

		local pos = Unit.world_position(units[math.random(#units)], 0)
		local world = state.world_proxy:get_world()
		local pts = SpatialSpawnUtlity.generate_points_in_donut(pos, 4, 10, 360, Quaternion.identity(), DROP_TRIES, 1, world)
		local pw = world and World.physics_world(world) or nil
		local at

		if type(pts) == "table" and pw then
			for _, p in ipairs(pts) do
				local gz = drop_ground(pw, p)

				if gz ~= nil then
					at = Vector3(p.x, p.y, gz + DROP_LIFT)

					break
				end
			end
		end

		if not at then
			local n = (G.drop_no_ground or 0) + 1

			G.drop_no_ground = n

			if n == 1 or n % DROP_NO_GROUND_LOG_STEP == 0 then
				log(string.format("drop: no solid ground in %d tries (count=%d)", type(pts) == "table" and #pts or 0, n))
			end

			return
		end

		local name = names[math.random(#names)]
		local item = LoadoutSettings.get_item("stratagems", name)
		local act = item.activation_time or 0
		local extra, wait = 0, 20

		if item.stratagem_type == "offensive" then
			wait = 15 + act
			extra = act < 2 and 2 or 0
		end

		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("drop_on") then
			local di = tonumber(cm.param("drop_interval", 20))
			if di and di >= 5 then wait = di end
		end

		spawn_drop(state, name, at, extra)

		G.drop_timer = wait
		G.drops = (G.drops or 0) + 1
		G.last_drop = name
	end

	-- V1.20.0 供 custom_modifiers.lua 调用：安全在玩家/指定位置空投战备、请求 Boss、触发随机换枪
	local function spawn_custom_drop(state, strat_name, near_pos)
		if type(state) ~= "table" or state.is_server ~= true then return false end
		local id = LoadoutSettings and LoadoutSettings.get_item_id_by_name and LoadoutSettings.get_item_id_by_name("stratagems", strat_name)
		if type(id) ~= "number" or id <= 0 then return false end
		local pos = near_pos
		if not pos then
			local units = players_avatars(state)
			if #units == 0 then return false end
			pos = Unit.world_position(units[math.random(#units)], 0)
		end
		local world = state.world_proxy and state.world_proxy:get_world()
		local pw = world and World.physics_world(world) or nil
		local at = pos
		local found_ground = false
		if world and pw and SpatialSpawnUtlity and SpatialSpawnUtlity.generate_points_in_donut then
			local pts = SpatialSpawnUtlity.generate_points_in_donut(pos, 2.5, 7, 360, Quaternion.identity(), 6, 1, world)
			if type(pts) == "table" then
				for _, p in ipairs(pts) do
					local gz = drop_ground(pw, p)
					if gz ~= nil then
						at = Vector3(p.x, p.y, gz + DROP_LIFT)
						found_ground = true
						break
					end
				end
			end
		end
		if pw and not found_ground then
			local gz0 = drop_ground(pw, pos)
			if gz0 ~= nil then
				at = Vector3(pos.x, pos.y, gz0 + DROP_LIFT)
				found_ground = true
			elseif type(pos) == "table" or type(pos) == "userdata" then
				local pz = tonumber(pos.z)
				if pz ~= nil and (pz <= GROUND_MIN or pz >= GROUND_MAX) then
					return false
				end
			end
		end
		spawn_drop(state, strat_name, at, 0)
		return true
	end

	-- ------------------------------------------------------------ Boss 入侵（难度 ≥ N12 每击杀 200 敌人出现阵营 Boss；默认原血量 30%）
	local BOSS_MIN_DIFF = 12
	local BOSS_KILL_STEP = 200
	local BOSS_DEFAULT_HP_MULT = 0.3
	local BOSS_INFO = {
		bugs = { unit = "characters/bug_boss/bug_boss", pkg = "resource_packages/race_bugs_boss",
			enemy_type = "bug_boss", label = "HIVE LORD" },
		cyborgs = { unit = "characters/cyborg_boss/cyborg_boss", pkg = "resource_packages/race_cyborgs_boss",
			enemy_type = "cyborg_boss", label = "SIEGE MECH" },
		illuminates = { unit = "characters/illuminate_boss/illuminate_boss", pkg = "resource_packages/race_illuminates_boss",
			enemy_type = "illuminate_boss", label = "GREAT EYE" }
	}
	local BOSS_TYPES = { bug_boss = true, cyborg_boss = true, illuminate_boss = true }
	local BOSS_TYPE_TO_RACE = { bug_boss = "bugs", cyborg_boss = "cyborgs", illuminate_boss = "illuminates" }

	local function replay_boss_pkg(gl)
		if type(gl) ~= "table" then
			return nil
		end

		local mtype = gl.mission_type_name

		if mtype == "boss" or mtype == "tutorial" then
			return nil
		end

		local need = false
		local race_opt = nil
		local mix_opt = nil
		local dict_races = {}
		local cm = rawget(_G, "CustomModifiersMod")
		local np = rawget(_G, "HellBoxNetPlayState")

		-- 1) 录像头中的自定义修正参数（boss_on / boss_rush / garrison=boss / vip=boss / ECA spawn_boss）
		if type(cm) == "table" then
			if type(cm.replay_param_on) == "function" then
				if cm.replay_param_on("boss_on") or cm.replay_param_on("boss_rush") then
					need = true
				end

				if cm.replay_param_on("mix_race_on") and type(cm.replay_param) == "function" then
					mix_opt = tostring(cm.replay_param("mix_races", "all"))
				end

				if not need and type(cm.replay_param) == "function" then
					if tostring(cm.replay_param("garrison_mode", "off")) ~= "off"
						and tostring(cm.replay_param("garrison_style", "mixed")) == "boss" then
						need = true
					elseif cm.replay_param_on("vip_mode")
						and tostring(cm.replay_param("vip_on_death", "wipe")) == "boss" then
						need = true
					end
				end
			end

			if type(cm.replay_param) == "function" then
				local ro = cm.replay_param("boss_race", nil)

				if type(ro) == "string" and ro ~= "" then
					race_opt = ro
				end
			end
		end

		if type(np) == "table" then
			local rc = np.replay_cmod

			if not need and type(rc) == "table" and type(rc.rules) == "table" then
				for i = 1, #rc.rules do
					local r = rc.rules[i]

					if type(r) == "table" and r.action == "spawn_boss" then
						need = true
						break
					end
				end
			end

			-- 2) 录像 Footer 字符串字典兜底：兼容旧玩法页 Boss 入侵、未记开关录像、以及三族 Boss 混出录像
			local nrec = type(np.player) == "table" and np.player.nrec or nil
			local dict = type(nrec) == "table" and nrec.dict or nil

			if type(dict) == "table" then
				for i = 1, #dict do
					local s = dict[i]

					if s == "entity_enemy_health_navmesh_mover_status__int20" or s == "rpc_on_boss_activated" then
						need = true
					elseif s == "characters/bug_boss/bug_boss" then
						need = true
						dict_races.bugs = true
					elseif s == "characters/cyborg_boss/cyborg_boss" then
						need = true
						dict_races.cyborgs = true
					elseif s == "characters/illuminate_boss/illuminate_boss" then
						need = true
						dict_races.illuminates = true
					end
				end
			end
		end

		if not need then
			return nil
		end

		local races = CMOD.resolve_boss_races(gl, race_opt, mix_opt)
		local seen = {}
		local entries = {}

		for i = 1, #races do
			local r = races[i]
			local info = BOSS_INFO[r]

			if info and info.pkg ~= gl.enemy_package_name and not seen[info.pkg] then
				seen[info.pkg] = true
				entries[#entries + 1] = { race = r, pkg = info.pkg }
			end
		end

		for _, r in ipairs(CMOD.RACES) do
			if dict_races[r] then
				local info = BOSS_INFO[r]

				if info and info.pkg ~= gl.enemy_package_name and not seen[info.pkg] then
					seen[info.pkg] = true
					entries[#entries + 1] = { race = r, pkg = info.pkg }
				end
			end
		end

		if #entries == 0 then
			return nil
		end

		return entries[1].pkg, entries[1].race, true, true, entries
	end

	local function boss_invasion_pkg(gl)
		if type(gl) ~= "table" then
			return nil
		end

		if is_replaying() then
			return replay_boss_pkg(gl)
		end

		if G.off then
			return nil
		end

		local c = live()
		local need_cmod, on_demand = false, false

		if G.role ~= "guest" then
			need_cmod, on_demand = CMOD.needs_boss_pkg()
		end

		local guest_boss = (G.role == "guest" and G.host_boss_on == true)
		local want = (c.custom == true and type(c.events) == "table" and c.events.boss_invasion == true) or need_cmod or guest_boss

		if not want then
			return nil
		end

		-- 单人无房间或开了多人拓展才允许加载 Boss；公开 4 人联机房不开多人拓展禁止刷 Boss，防野人缺包闪退
		if G.role ~= "guest" and not CMOD.boss_host_ok() then
			return nil
		end

		local mtype = gl.mission_type_name

		if mtype == "boss" or mtype == "tutorial" then
			return nil
		end

		local diff = tonumber(gl.difficulty) or 0
		local min_diff = (G.role == "guest" and tonumber(G.host_boss_min_diff)) or tonumber(c.boss_min_diff) or BOSS_MIN_DIFF
		local race_opt = (G.role == "guest" and G.host_boss_race) or c.boss_race or nil
		local mix_opt = (G.role == "guest" and G.host_mix_races) or c.mix_races or nil

		if G.role ~= "guest" then
			local cm = rawget(_G, "CustomModifiersMod")
			local bp = (type(cm) == "table" and type(cm.boss_params) == "function") and cm.boss_params() or nil

			if type(bp) == "table" and type(bp.min_diff) == "number" then
				min_diff = bp.min_diff
			elseif on_demand and not (G.cfg.custom == true and type(G.cfg.events) == "table" and G.cfg.events.boss_invasion == true) then
				min_diff = 1
			end

			if type(bp) == "table" and type(bp.race) == "string" and bp.race ~= "" then
				race_opt = bp.race
			end

			if not mix_opt then
				mix_opt = CMOD.needs_mix_races()
			end
		end

		if diff < min_diff then
			return nil
		end

		local races = CMOD.resolve_boss_races(gl, race_opt, mix_opt)
		local seen = {}
		local entries = {}

		for i = 1, #races do
			local r = races[i]
			local info = BOSS_INFO[r]

			if info and info.pkg ~= gl.enemy_package_name and not seen[info.pkg] then
				seen[info.pkg] = true
				entries[#entries + 1] = { race = r, pkg = info.pkg }
			end
		end

		if #entries == 0 then
			return nil
		end

		return entries[1].pkg, entries[1].race, (c.boss_on_demand == true), false, entries
	end

	local function unload_boss_pkg(gl)
		if type(gl) ~= "table" then
			return
		end

		local pkgs = rawget(gl, "_hb_boss_pkgs")
		local pkg = rawget(gl, "_hb_boss_pkg")

		if not pkg and (type(pkgs) ~= "table" or #pkgs == 0) then
			return
		end

		rawset(gl, "_hb_boss_pkg", nil)
		rawset(gl, "_hb_boss_pkgs", nil)
		rawset(gl, "_hb_boss_race", nil)
		rawset(gl, "_hb_boss_invasion", nil)
		rawset(gl, "_hb_boss_ondemand", nil)

		local pm = rawget(_G, "Boot") and Boot.package_manager
		local seen = {}

		if type(pkgs) == "table" and #pkgs > 0 then
			for i = 1, #pkgs do
				local it = pkgs[i]
				local p = type(it) == "table" and it.pkg or nil

				if p and not seen[p] then
					seen[p] = true
					if type(pm) == "table" and type(pm.unload_package) == "function" then
						pcall(pm.unload_package, pm, p)
					end
					log("boss_invasion: unload " .. tostring(p))
				end
			end
		elseif pkg then
			if type(pm) == "table" and type(pm.unload_package) == "function" then
				pcall(pm.unload_package, pm, pkg)
			end
			log("boss_invasion: unload " .. tostring(pkg))
		end
	end

	-- 三族怪物混编跨阵营资源包（单人/多人拓展房主/客机/回放统一预加载与卸载）
	function CMOD.replay_mix_pkgs(gl)
		if type(gl) ~= "table" then
			return nil
		end

		local mtype = gl.mission_type_name

		if mtype == "boss" or mtype == "tutorial" then
			return nil
		end

		local home = gl.enemy
		local seen = {}
		local out = {}
		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) == "table" and type(cm.replay_param_on) == "function" and cm.replay_param_on("mix_race_on") then
			local opt = type(cm.replay_param) == "function" and tostring(cm.replay_param("mix_races", "all")) or "all"
			local extra = CMOD.resolve_mix_races(home, opt)

			for i = 1, #extra do
				local r = extra[i]
				local pkg = CMOD.RACE_PKGS[r]

				if pkg and pkg ~= gl.enemy_package_name and not seen[pkg] then
					seen[pkg] = true
					out[#out + 1] = { race = r, pkg = pkg }
				end
			end
		end

		-- 回放 Footer 字典兜底：扫描非本族普通怪物单位路径，防录像头缺失 cmod 时缺包闪退
		local np = rawget(_G, "HellBoxNetPlayState")
		local nrec = type(np) == "table" and type(np.player) == "table" and np.player.nrec or nil
		local dict = type(nrec) == "table" and nrec.dict or nil

		if type(dict) == "table" then
			for i = 1, #dict do
				local s = dict[i]

				if type(s) == "string" and s:sub(1, 11) == "characters/" and not s:find("_boss", 1, true) then
					local r = nil

					if s:sub(1, 15) == "characters/bug_" then
						r = "bugs"
					elseif s:sub(1, 18) == "characters/cyborg_" then
						r = "cyborgs"
					elseif s:sub(1, 22) == "characters/illuminate_" then
						r = "illuminates"
					end

					if r and r ~= home then
						local pkg = CMOD.RACE_PKGS[r]

						if pkg and pkg ~= gl.enemy_package_name and not seen[pkg] then
							seen[pkg] = true
							out[#out + 1] = { race = r, pkg = pkg }
						end
					end
				end
			end
		end

		return #out > 0 and out or nil
	end

	function CMOD.mix_race_pkgs(gl)
		if type(gl) ~= "table" then
			return nil, false
		end

		if is_replaying() then
			return CMOD.replay_mix_pkgs(gl), true
		end

		if G.off then
			return nil, false
		end

		local mtype = gl.mission_type_name

		if mtype == "boss" or mtype == "tutorial" then
			return nil, false
		end

		local opt = nil

		if G.role == "guest" then
			opt = G.host_mix_races
			if not opt then
				local c = live()

				if type(c) == "table" and type(c.mix_races) == "string" and CMOD.MIX_RACE_SETS[c.mix_races] then
					opt = c.mix_races
				end
			end
		else
			if not CMOD.boss_host_ok() then
				return nil, false
			end

			opt = CMOD.needs_mix_races()
			if not opt then
				local c = live()

				if type(c) == "table" and type(c.mix_races) == "string" and CMOD.MIX_RACE_SETS[c.mix_races] then
					opt = c.mix_races
				end
			end
		end

		if not opt then
			return nil, false
		end

		local extra = CMOD.resolve_mix_races(gl.enemy, opt)
		local out = {}

		for i = 1, #extra do
			local r = extra[i]
			local pkg = CMOD.RACE_PKGS[r]

			if pkg and pkg ~= gl.enemy_package_name then
				out[#out + 1] = { race = r, pkg = pkg }
			end
		end

		return (#out > 0 and out or nil), false
	end

	function CMOD.unload_mix_pkgs(gl)
		if type(gl) ~= "table" then
			return
		end

		local pkgs = rawget(gl, "_hb_mix_pkgs")

		if type(pkgs) ~= "table" or #pkgs == 0 then
			return
		end

		rawset(gl, "_hb_mix_pkgs", nil)
		rawset(gl, "_hb_mix_races", nil)

		local pm = rawget(_G, "Boot") and Boot.package_manager

		for i = 1, #pkgs do
			local it = pkgs[i]
			local pkg = type(it) == "table" and it.pkg or nil

			if pkg then
				if type(pm) == "table" and type(pm.unload_package) == "function" then
					pcall(pm.unload_package, pm, pkg)
				end

				log("mix_race: unload " .. tostring(pkg))
			end
		end
	end

	function G.mix_host_ok()
		return CMOD.boss_host_ok()
	end

	function G.online_mix_races(gl)
		if type(gl) ~= "table" then
			return nil
		end

		local pkgs = rawget(gl, "_hb_mix_pkgs")

		if type(pkgs) ~= "table" or #pkgs == 0 then
			return nil
		end

		local pm = rawget(_G, "Boot") and Boot.package_manager
		local out = {}

		for i = 1, #pkgs do
			local it = pkgs[i]

			if type(it) == "table" and it.race and it.pkg then
				local online = true

				if type(pm) == "table" and type(pm.is_package_online) == "function" then
					local ok, yes = pcall(pm.is_package_online, pm, it.pkg)

					online = ok and yes == true
				end

				if online then
					out[#out + 1] = it.race
				end
			end
		end

		return #out > 0 and out or nil
	end

	local function wrap_boss_level(cls)
		if type(cls) ~= "table" or rawget(cls, "_hb_play_boss_level") then
			return
		end

		local orig_load = rawget(cls, "load_resources")

		if type(orig_load) == "function" then
			cls.load_resources = function(self, sync, ...)
				local r = { orig_load(self, sync, ...) }

				pcall(function()
					pcall(G.refresh_role)

					local pkg, brace, on_demand, replay_only, bentries = boss_invasion_pkg(self)
					local pm = rawget(_G, "Boot") and Boot.package_manager
					local boss_seen = {}

					if type(pm) == "table" and type(pm.load_package) == "function" then
						local blist = (type(bentries) == "table" and #bentries > 0) and bentries or (pkg and { { race = brace, pkg = pkg } } or nil)

						if type(blist) == "table" and #blist > 0 then
							local loaded_boss = {}

							for i = 1, #blist do
								local it = blist[i]

								if type(it) == "table" and it.pkg and it.pkg ~= self.enemy_package_name and not boss_seen[it.pkg] then
									boss_seen[it.pkg] = true
									pm:load_package(it.pkg, sync)
									loaded_boss[#loaded_boss + 1] = { race = it.race, pkg = it.pkg }
									log(string.format("boss_invasion: load %s (race=%s, N%s, %s)", it.pkg, tostring(it.race), tostring(self.difficulty), replay_only and "replay" or tostring(G.role or "?")))
								end
							end

							if #loaded_boss > 0 then
								rawset(self, "_hb_boss_pkgs", loaded_boss)
								rawset(self, "_hb_boss_pkg", loaded_boss[1].pkg)
								rawset(self, "_hb_boss_race", loaded_boss[1].race)
								if not replay_only then
									rawset(self, "_hb_boss_invasion", true)
									rawset(self, "_hb_boss_ondemand", on_demand and true or nil)
								end
							end
						end
					end

					local mpkgs, mreplay = CMOD.mix_race_pkgs(self)

					if type(mpkgs) == "table" and #mpkgs > 0 and type(pm) == "table" and type(pm.load_package) == "function" then
						local loaded_list = {}
						local race_map = {}

						if type(self.enemy) == "string" then
							race_map[self.enemy] = true
						end

						for i = 1, #mpkgs do
							local it = mpkgs[i]

							if type(it) == "table" and it.pkg and it.pkg ~= self.enemy_package_name and not boss_seen[it.pkg] then
								pm:load_package(it.pkg, sync)
								loaded_list[#loaded_list + 1] = it
								race_map[it.race] = true
								log(string.format("mix_race: load %s (race=%s, home=%s, N%s, %s)", it.pkg, tostring(it.race), tostring(self.enemy), tostring(self.difficulty), mreplay and "replay" or tostring(G.role or "?")))
							end
						end

						if #loaded_list > 0 then
							rawset(self, "_hb_mix_pkgs", loaded_list)
							rawset(self, "_hb_mix_races", race_map)
						end
					end
				end)

				return unpack(r)
			end
		end

		local orig_has = rawget(cls, "has_loaded_resources")

		if type(orig_has) == "function" then
			cls.has_loaded_resources = function(self, ...)
				local loaded = orig_has(self, ...)

				if not loaded then
					return false
				end

				local pm = rawget(_G, "Boot") and Boot.package_manager
				local has_online = type(pm) == "table" and type(pm.is_package_online) == "function"
				local bpkgs = rawget(self, "_hb_boss_pkgs")

				if type(bpkgs) == "table" and #bpkgs > 0 then
					if has_online then
						for i = 1, #bpkgs do
							local it = bpkgs[i]

							if type(it) == "table" and it.pkg and not pm:is_package_online(it.pkg) then
								return false
							end
						end
					end
				else
					local pkg = rawget(self, "_hb_boss_pkg")

					if pkg and has_online and not pm:is_package_online(pkg) then
						return false
					end
				end

				local mpkgs = rawget(self, "_hb_mix_pkgs")

				if type(mpkgs) == "table" and has_online then
					for i = 1, #mpkgs do
						local it = mpkgs[i]

						if type(it) == "table" and it.pkg and not pm:is_package_online(it.pkg) then
							return false
						end
					end
				end

				return true
			end
		end

		local orig_size = rawget(cls, "get_package_size_in_bytes")

		if type(orig_size) == "function" then
			cls.get_package_size_in_bytes = function(self, ...)
				local total = orig_size(self, ...)

				if type(total) == "number" then
					local pm = rawget(_G, "Boot") and Boot.package_manager

					if type(pm) == "table" and type(pm.get_size_in_bytes) == "function" then
						local bpkgs = rawget(self, "_hb_boss_pkgs")

						if type(bpkgs) == "table" and #bpkgs > 0 then
							for i = 1, #bpkgs do
								local it = bpkgs[i]

								if type(it) == "table" and it.pkg then
									local ok, extra = pcall(pm.get_size_in_bytes, pm, it.pkg)

									if ok and type(extra) == "number" then
										total = total + extra
									end
								end
							end
						else
							local pkg = rawget(self, "_hb_boss_pkg")

							if pkg then
								local ok, extra = pcall(pm.get_size_in_bytes, pm, pkg)

								if ok and type(extra) == "number" then
									total = total + extra
								end
							end
						end

						local mpkgs = rawget(self, "_hb_mix_pkgs")

						if type(mpkgs) == "table" then
							for i = 1, #mpkgs do
								local it = mpkgs[i]

								if type(it) == "table" and it.pkg then
									local ok, extra = pcall(pm.get_size_in_bytes, pm, it.pkg)

									if ok and type(extra) == "number" then
										total = total + extra
									end
								end
							end
						end
					end
				end

				return total
			end
		end

		local orig_loaded = rawget(cls, "get_package_loaded_bytes")

		if type(orig_loaded) == "function" then
			cls.get_package_loaded_bytes = function(self, ...)
				local total = orig_loaded(self, ...)

				if type(total) == "number" then
					local pm = rawget(_G, "Boot") and Boot.package_manager

					if type(pm) == "table" and type(pm.get_loaded_bytes) == "function" then
						local bpkgs = rawget(self, "_hb_boss_pkgs")

						if type(bpkgs) == "table" and #bpkgs > 0 then
							for i = 1, #bpkgs do
								local it = bpkgs[i]

								if type(it) == "table" and it.pkg then
									local ok, extra = pcall(pm.get_loaded_bytes, pm, it.pkg)

									if ok and type(extra) == "number" then
										total = total + extra
									end
								end
							end
						else
							local pkg = rawget(self, "_hb_boss_pkg")

							if pkg then
								local ok, extra = pcall(pm.get_loaded_bytes, pm, pkg)

								if ok and type(extra) == "number" then
									total = total + extra
								end
							end
						end

						local mpkgs = rawget(self, "_hb_mix_pkgs")

						if type(mpkgs) == "table" then
							for i = 1, #mpkgs do
								local it = mpkgs[i]

								if type(it) == "table" and it.pkg then
									local ok, extra = pcall(pm.get_loaded_bytes, pm, it.pkg)

									if ok and type(extra) == "number" then
										total = total + extra
									end
								end
							end
						end
					end
				end

				return total
			end
		end

		local orig_rel = rawget(cls, "release_enemy_package")

		if type(orig_rel) == "function" then
			cls.release_enemy_package = function(self, ...)
				pcall(unload_boss_pkg, self)
				pcall(CMOD.unload_mix_pkgs, self)

				return orig_rel(self, ...)
			end
		end

		local orig_unload = rawget(cls, "unload_resources")

		if type(orig_unload) == "function" then
			cls.unload_resources = function(self, ...)
				pcall(unload_boss_pkg, self)
				pcall(CMOD.unload_mix_pkgs, self)

				return orig_unload(self, ...)
			end
		end

		cls._hb_play_boss_level = true
	end

	local function boss_reset()
		local bs = G.boss

		if type(bs) == "table" then
			if bs.hud_id and type(bs.hud_ref) == "table"
				and type(bs.hud_ref.unregister_plugin) == "function" then
				pcall(bs.hud_ref.unregister_plugin, bs.hud_ref, bs.hud_id)
			end

			if type(bs.counted) == "table" then
				for k in pairs(bs.counted) do bs.counted[k] = nil end
			end

			if type(bs.ui_states) == "table" then
				for k in pairs(bs.ui_states) do bs.ui_states[k] = nil end
			end

			if type(bs.hp_pending) == "table" then
				for k in pairs(bs.hp_pending) do bs.hp_pending[k] = nil end
			end
		end

		G.boss = nil
		G.hellbomb_boss_hits = setmetatable({}, { __mode = "k" })
	end

	local function boss_record_kill(bs, unit)
		if type(bs) ~= "table" or unit == nil or bs.counted[unit] then
			return false
		end

		bs.counted[unit] = true
		bs.kills = bs.kills + 1

		-- 仅当按击杀触发且非按需召唤 / 非 Boss Rush 时按击杀数累加 pending
		if not bs.on_demand_only and (bs.trigger or "kills") == "kills" and not bs.rush then
			while bs.kills >= bs.next_kill do
				bs.pending = bs.pending + 1
				bs.next_kill = bs.next_kill + (bs.kill_step or BOSS_KILL_STEP)
			end
		end

		return true
	end

	local function boss_on_killed_event(unit)
		local bs = G.boss

		if type(bs) ~= "table" or not bs.active_host or G.off then
			return
		end

		if EntityAux.has_component(unit, "enemy") then
			boss_record_kill(bs, unit)
		end
	end

	local function wrap_boss_kills(hc)
		if type(hc) ~= "table" then
			return
		end

		local orig = hc.trigger_event

		if type(orig) == "function" and not rawget(hc, "_hb_play_boss_kills") then
			hc.trigger_event = function(self, ev, unit, ...)
				if ev == "on_killed" and unit ~= nil then
					pcall(boss_on_killed_event, unit)
				end

				return orig(self, ev, unit, ...)
			end
			hc._hb_play_boss_kills = true
		end

		-- NUX-223 地狱火炸弹（Hellbomb）对 Boss 伤害适配（方案 A：无视护甲/护盾，造成 max(25000, Boss最大血量 × 25%)；
		-- 仅房主权威 command_master 生效，对普通怪/队友/建筑完全保持原版 4000，按 (hellbomb, boss) 去重防多段重复放大）
		local orig_cm = hc.command_master

		if type(orig_cm) == "function" and not rawget(hc, "_hb_play_hellbomb_boss") then
			G.hellbomb_boss_hits = G.hellbomb_boss_hits or setmetatable({}, { __mode = "k" })

			G._is_boss_unit = function(unit)
				local lsm = rawget(_G, "LuaSettingsManager")
				if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
					local ok_s, set = pcall(lsm.get_settings_by_unit, lsm, unit)
					local et = ok_s and type(set) == "table" and type(set.enemy_info) == "table" and set.enemy_info.enemy_type
					if et and BOSS_TYPES[et] then
						return true
					end
				end
				local U = rawget(_G, "Unit")
				if type(U) == "table" and type(U.is_a) == "function" then
					for _, bi in pairs(BOSS_INFO) do
						local ok_a, matched = pcall(U.is_a, unit, bi.unit)
						if ok_a and matched == true then
							return true
						end
					end
				end
				return false
			end

			hc.command_master = function(self, unit, ctx, cmd, data, a6)
				if not G.off and cmd == "do_damage" and type(data) == "table" then
					local pwr = data.power
					if type(pwr) == "number" and pwr >= 1000 then
						local atk = data.attacker_unit
						if atk ~= nil and unit ~= nil then
							local ea = rawget(_G, "EntityAux")
							local U = rawget(_G, "Unit")
							if type(ea) == "table" and type(ea.has_component) == "function"
								and type(U) == "table" and type(U.alive) == "function"
								and U.alive(atk) and U.alive(unit)
								and ea.has_component(atk, "hellbomb")
								and ea.has_component(unit, "enemy")
								and G._is_boss_unit(unit) then
								local hits = G.hellbomb_boss_hits
								if type(hits) ~= "table" then
									hits = setmetatable({}, { __mode = "k" })
									G.hellbomb_boss_hits = hits
								end
								local by_hb = hits[atk]
								if not (type(by_hb) == "table" and by_hb[unit]) then
									if type(by_hb) ~= "table" then
										by_hb = setmetatable({}, { __mode = "k" })
										hits[atk] = by_hb
									end
									by_hb[unit] = true

									local max_hp = 0
									if type(ea.state) == "function" then
										local ok_h, shs = pcall(ea.state, unit, "health")
										if ok_h and type(shs) == "table" and type(shs.max_hitpoints) == "number" and shs.max_hitpoints > 0 then
											max_hp = shs.max_hitpoints
										end
									end
									if max_hp <= 0 and type(ctx) == "table" then
										if type(ctx.state) == "table" and type(ctx.state.max_hitpoints) == "number" and ctx.state.max_hitpoints > 0 then
											max_hp = ctx.state.max_hitpoints
										elseif type(ctx.settings) == "table" and type(ctx.settings.health_info) == "table"
											and type(ctx.settings.health_info.health) == "number" and ctx.settings.health_info.health > 0 then
											max_hp = ctx.settings.health_info.health
										end
									end

									local boss_dmg = math.max(25000, math.floor(max_hp * 0.25 + 0.5))
									local nd = {}
									for k, v in pairs(data) do
										nd[k] = v
									end
									nd.power = boss_dmg
									nd.ignore_armor = true
									nd.ignore_shields = true
									return orig_cm(self, unit, ctx, cmd, nd, a6)
								end
							end
						end
					end
				end

				return orig_cm(self, unit, ctx, cmd, data, a6)
			end
			hc._hb_play_hellbomb_boss = true
		end
	end

	local function boss_pick_spawn_pos(state, ppos)
		local world = state.world_proxy and state.world_proxy:get_world()
		local pw = world and World.physics_world(world) or nil

		for _, ring in ipairs({ { 15, 25, 12 }, { 10, 32, 16 } }) do
			local ok, pts = pcall(SpatialSpawnUtlity.generate_points_in_donut, ppos, ring[1], ring[2], 360,
				Quaternion.identity(), ring[3], 1, world)

			if ok and type(pts) == "table" then
				for _, p in ipairs(pts) do
					local z = drop_ground(pw, p)

					if z then
						return Vector3(p.x, p.y, z)
					end
				end
			end
		end

		-- 兜底：若物理射线不可用（或极特殊地形），直接取环上第一个点
		local ok, pts = pcall(SpatialSpawnUtlity.generate_points_in_donut, ppos, 14, 22, 360, Quaternion.identity(), 4, 1, world)

		if ok and type(pts) == "table" and pts[1] then
			return pts[1]
		end

		return nil
	end

	function CMOD.pick_next_boss(bs)
		if type(bs) ~= "table" then
			return nil, nil
		end

		local entries = bs.boss_entries

		if type(entries) ~= "table" or #entries <= 1 then
			return bs.enemy, bs.pkg
		end

		local pm = rawget(_G, "Boot") and Boot.package_manager
		local has_online = type(pm) == "table" and type(pm.is_package_online) == "function"
		local online = {}

		for i = 1, #entries do
			local it = entries[i]

			if type(it) == "table" and it.race and BOSS_INFO[it.race] then
				local ok_on = true

				if has_online and it.pkg then
					local ok, yes = pcall(pm.is_package_online, pm, it.pkg)

					ok_on = ok and yes == true
				end

				if ok_on then
					online[#online + 1] = it
				end
			end
		end

		if #online == 0 then
			return nil, nil
		end

		if #online == 1 then
			bs.last_boss_race = online[1].race
			return online[1].race, online[1].pkg
		end

		local bag = bs.boss_bag

		if type(bag) ~= "table" then
			bag = {}
			bs.boss_bag = bag
		end

		-- 从洗牌袋里优先抽取仍在线的条目；袋空时按 Fisher-Yates 重洗，并避免与上一只 Boss 连续撞车
		while #bag > 0 do
			local pick = table.remove(bag)

			if type(pick) == "table" and pick.race and BOSS_INFO[pick.race] then
				local ok_on = true

				if has_online and pick.pkg then
					local ok, yes = pcall(pm.is_package_online, pm, pick.pkg)

					ok_on = ok and yes == true
				end

				if ok_on then
					bs.last_boss_race = pick.race
					return pick.race, pick.pkg
				end
			end
		end

		for i = 1, #online do
			bag[i] = online[i]
		end

		for i = #bag, 2, -1 do
			local j = math.random(i)

			bag[i], bag[j] = bag[j], bag[i]
		end

		-- table.remove 从末尾弹出；若末尾恰好和上一只同阵营，把它换到开头确保无缝轮换
		if bs.last_boss_race and #bag > 1 and bag[#bag].race == bs.last_boss_race then
			bag[1], bag[#bag] = bag[#bag], bag[1]
		end

		local pick = table.remove(bag)

		bs.last_boss_race = pick.race
		return pick.race, pick.pkg
	end

	G.pick_next_boss = CMOD.pick_next_boss

	local function spawn_invaded_boss(state, bs)
		local spawn_race, spawn_pkg = CMOD.pick_next_boss(bs)
		local info = spawn_race and BOSS_INFO[spawn_race] or nil

		if not info or not state.entity_spawner or type(state.entity_spawner.spawn_entity) ~= "function" then
			return false
		end

		local pm = rawget(_G, "Boot") and Boot.package_manager

		if type(pm) == "table" and type(pm.is_package_online) == "function" and spawn_pkg then
			local ok_on, online = pcall(pm.is_package_online, pm, spawn_pkg)

			if not (ok_on and online) then
				return false
			end
		end

		local units = players_avatars(state)

		if #units == 0 then
			return false
		end

		local ppos = Unit.world_position(units[math.random(#units)], 0)
		local pos = boss_pick_spawn_pos(state, ppos)

		if not pos then
			return false
		end

		local dir_v = ppos - pos

		dir_v.z = 0

		local rot = (Vector3.length(dir_v) > 0.01) and Quaternion.look(Vector3.normalize(dir_v), Vector3.up())
			or Quaternion.identity()
		local bset = rawget(_G, "BossSettings")
		local binfo = type(bset) == "table" and type(bset.boss_spawn_info) == "table" and bset.boss_spawn_info[spawn_race]
		local unit_path = (type(binfo) == "table" and binfo.unit_path) or info.unit

		-- 不调用 encounter_manager:add_migrated_enemy：普通高难关常满怪，原版 add_migrated_enemy 超上限时会直接秒杀新怪
		local boss = state.entity_spawner:spawn_entity(unit_path, pos, rot)

		if not boss then
			return false
		end

		local hp_mult = type(bs.hp_mult) == "number" and bs.hp_mult or BOSS_DEFAULT_HP_MULT

		if math.abs(hp_mult - 1.0) > 0.01 then
			local applied = false
			local hs = EntityAux.state(boss, "health")

			if type(hs) == "table" and type(hs.max_hitpoints) == "number" and hs.max_hitpoints > 0 then
				local new_max = math.max(1, math.floor(hs.max_hitpoints * hp_mult + 0.5))
				local bus = rawget(_G, "HellBoxBus")

				if type(bus) == "table" and type(bus.hp_cap) == "function" then
					new_max = math.min(new_max, bus.hp_cap(boss))
				end

				hs.max_hitpoints = new_max
				hs.hitpoints = new_max
				pcall(EntityAux.queue_command_master, boss, "health", "set_hitpoints", new_max)
				applied = true
			end

			if not applied then
				bs.hp_pending = bs.hp_pending or {}
				bs.hp_pending[boss] = hp_mult
			end
		end

		bs.spawned = bs.spawned + 1
		log(string.format("boss_invasion: spawned #%d %s (%s) hp_mult=%.2f at kills=%d", bs.spawned, tostring(spawn_race), unit_path, hp_mult, bs.kills))

		return true
	end

	-- Boss 入侵专属 AI / 体积计算 / 索敌与脱卡优化（仅对开了 Boss 入侵的普通关卡生效，原版 Boss 战完全不动；虫族 Boss 自带钻地瞬移不改）
	local function shallow_copy(t)
		if type(t) ~= "table" then
			return t
		end

		local out = {}

		for k, v in pairs(t) do
			out[k] = v
		end

		return out
	end

	local function tune_invaded_boss(unit, ctx, et)
		if type(ctx) ~= "table" or type(ctx.settings) ~= "table" or ctx._hb_inv_tuned then
			return
		end

		local s = shallow_copy(ctx.settings)
		local ei = shallow_copy(s.enemy_info)
		local si = shallow_copy(s.steering_info)
		local fi = shallow_copy(s.flocking_info)

		s.enemy_info = ei
		s.steering_info = si
		s.flocking_info = fi

		if et == "cyborg_boss" then
			-- 逻辑避障/碰撞计算半径减半，提高机动/转向/冲锋意愿，屏蔽掉血乱跑
			s.unit_radius = 2
			if si then
				si.feeler_length = 4.5
				si.avoidance_factor = 1.2
			end
			if fi then
				fi.separation_radius = 3
				fi.separation_factor = 3
			end
			if ei then
				ei.movement_speed = 6.5
				ei.rush_movement_speed = 10.5
				ei.turn_speed = 2.4
				ei.acceleration = 5.0
				ei.turret_turn_speed = 0.5
				ei.aggro_range = 200
				ei.rush_stop_obstacle_distance = 3.5
				ei.rush_distance_requirement = { 0, 22 }
				ei.rush_angle_requirement = 70
				ei.rush_cooldown = 2
				ei.avoid_hp_diff = 99999999
			end
			if type(s.boss_info) == "table" then
				local bi = shallow_copy(s.boss_info)
				bi.activation_range = 200
				bi.activation_time = 1.5
				s.boss_info = bi
			end
			if type(ctx.state) == "table" then
				ctx.state.full_feeler_length = false
			end
		elseif et == "illuminate_boss" then
			-- 降低避障斥力与触须长度，大幅提升漂浮追击与转向速度，减少高频掉血逃跑
			s.unit_radius = 1.2
			if si then
				si.feeler_length = 4.5
				si.avoidance_factor = 1.8
			end
			if fi then
				fi.separation_radius = 2.5
			end
			if ei then
				ei.movement_speed = 6.0
				ei.movement_speed_close_to_target = 2.2
				ei.laser_move_speed = 2.8
				ei.turn_speed = 0.8
				ei.laser_turn_speed = 1.3
				ei.acceleration = 14
				ei.aggro_range = 200
				ei.wanted_distance_to_target = 14
				ei.avoid_hp_diff = 4000
				ei.idle_wait_time_min = 0.3
				ei.idle_wait_time_max = 0.6
			end
		else
			ctx._hb_inv_tuned = true
			return
		end

		ctx.settings = s
		ctx._hb_inv_tuned = true
		log(string.format("boss_invasion: tuned %s AI for normal map", tostring(et)))
	end

	local function boss_ai_tick(state, bs, dt)
		local em = state and state.entity_manager
		local groups = em and em.component_name_to_contexts
		local masters = groups and groups.enemy and groups.enemy.master

		if type(masters) ~= "table" then
			return
		end

		local avatars = players_avatars(state)

		if #avatars == 0 then
			return
		end

		bs.track = bs.track or setmetatable({}, { __mode = "k" })

		local now = Application.time_since_launch()

		for u, ctx in pairs(masters) do
			local et = type(ctx) == "table" and type(ctx.settings) == "table"
				and type(ctx.settings.enemy_info) == "table" and ctx.settings.enemy_info.enemy_type

			if (et == "cyborg_boss" or et == "illuminate_boss") and Unit.alive(u) then
				local st = ctx.state
				local hs = st and st.health_state

				if hs and not hs.is_dead and not hs.is_downed then
					if not ctx._hb_inv_tuned then
						tune_invaded_boss(u, ctx, et)
					end

					local bpos = Unit.world_position(u, 0)
					local nearest_u, nearest_p, nearest_d

					for _, av in ipairs(avatars) do
						local ap = Unit.world_position(av, 0)
						local d = Vector3.distance(bpos, ap)

						if not nearest_d or d < nearest_d then
							nearest_u, nearest_p, nearest_d = av, ap, d
						end
					end

					if nearest_u then
						-- 丢仇恨或目标太远时主动锁定最近存活玩家
						if not st.target_unit or not Unit.alive(st.target_unit) then
							st.target_unit = nearest_u
						end

						local cur_name = type(st.current_state) == "table" and st.current_state.name or ""
						local busy = (cur_name == "CyborgBossStateSpawning" or cur_name == "CyborgBossStateLocked"
							or cur_name == "CyborgBossStateDead" or cur_name == "CyborgBossStateConstitution"
							or cur_name == "IlluminateBossStateSpawning" or cur_name == "IlluminateBossStateDead")

						local tr = bs.track[u]

						if not tr then
							tr = { x = bpos.x, y = bpos.y, t = now, cd = 0 }
							bs.track[u] = tr
						end

						if not busy then
							local dx, dy = bpos.x - tr.x, bpos.y - tr.y
							local moved_sq = dx * dx + dy * dy

							if moved_sq >= 3.24 then
								tr.x, tr.y, tr.t = bpos.x, bpos.y, now
							end

							local stuck = (nearest_d > 15 and (now - tr.t) >= 4.5)
							local too_far = (nearest_d > 58)

							if (stuck or too_far) and now >= (tr.cd or 0) then
								local new_pos = boss_pick_spawn_pos(state, nearest_p)

								if new_pos then
									local dir_v = nearest_p - new_pos
									dir_v.z = 0
									local rot = (Vector3.length(dir_v) > 0.01)
										and Quaternion.look(Vector3.normalize(dir_v), Vector3.up())
										or Quaternion.identity()

									pcall(Unit.teleport_local_position, u, 0, new_pos)
									pcall(Unit.teleport_local_rotation, u, 0, rot)

									local nm = groups.navmesh_mover and groups.navmesh_mover.master and groups.navmesh_mover.master[u]
									if nm and nm.state then
										nm.state.position_x = new_pos.x
										nm.state.position_y = new_pos.y
										nm.state.position_z = new_pos.z
										if type(nm.state.position) == "table" then
											nm.state.position.x = new_pos.x
											nm.state.position.y = new_pos.y
											nm.state.position.z = new_pos.z
										end
										nm.state.force_move = true
									end

									st.target_unit = nearest_u
									tr.x, tr.y, tr.t = new_pos.x, new_pos.y, now
									tr.cd = now + 8
									log(string.format("boss_invasion: reposition %s (%s, dist=%.1f)", tostring(et), too_far and "too_far" or "stuck", nearest_d))
								end
							end
						else
							tr.x, tr.y, tr.t = bpos.x, bpos.y, now
						end
					end
				end
			end
		end
	end

	local function localized_boss_name(race, seed, home_race, home_name)
		if race and race == home_race and type(home_name) == "string" and home_name ~= "" then
			return home_name
		end

		local bset = rawget(_G, "BossSettings")
		local lm = rawget(_G, "LocalizationManager")

		if race and type(bset) == "table" and type(lm) == "table" and type(lm.string) == "function" then
			local prefs = type(bset.boss_prefix_names) == "table" and bset.boss_prefix_names[race]
			local suffs = type(bset.boss_suffix_names) == "table" and bset.boss_suffix_names[race]

			if type(prefs) == "table" and #prefs > 0 and type(suffs) == "table" and #suffs > 0 then
				local salt = (race == "bugs" and 101) or (race == "cyborgs" and 202) or 303
				local s = math.abs(math.floor(tonumber(seed) or 1))
				local pk = prefs[((s + salt) % #prefs) + 1]
				local sk = suffs[((math.floor(s / 7) + salt) % #suffs) + 1]
				local ok_p, pref = pcall(lm.string, lm, pk)
				local ok_s, suff = pcall(lm.string, lm, sk)

				if ok_p and ok_s and type(pref) == "string" and type(suff) == "string" and pref ~= "" and suff ~= "" and pref ~= pk and suff ~= sk then
					if type(lm.string_format) == "function" then
						local ok_f, fmt = pcall(lm.string_format, lm, "boss_name_format", "#BOSS_PREFIX", pref, "#BOSS_SUFFIX", suff)

						if ok_f and type(fmt) == "string" and fmt ~= "" and fmt ~= "boss_name_format" then
							return fmt
						end
					end

					return pref .. " " .. suff
				end
			end
		end

		local info = race and BOSS_INFO[race]

		return (info and info.label) or "BOSS"
	end

	G.localized_boss_name = localized_boss_name

	local function boss_draw_hud(state, bs, hd_gui, dt)
		if G.off or not state or not state.entity_manager or not state.hud then
			return
		end

		local enemies = state.entity_manager:get_slave_entities("enemy")

		if type(enemies) ~= "table" then
			return
		end

		local bosses = {}

		for u, data in pairs(enemies) do
			local et = type(data) == "table" and type(data.settings) == "table"
				and type(data.settings.enemy_info) == "table" and data.settings.enemy_info.enemy_type

			if et and BOSS_TYPES[et] and Unit.alive(u) then
				local hs = EntityAux.state(u, "health")

				if hs and not hs.is_dead then
					bosses[#bosses + 1] = { u = u, hs = hs, et = et }
				end
			end
		end

		if #bosses == 0 then
			return
		end

		local info = BOSS_INFO[bs.enemy]
		local base_name = (bs.boss_names and bs.boss_names[bs.enemy]) or bs.boss_name or (info and info.label) or "BOSS"
		local type_counts = {}

		for i = 1, #bosses do
			local et = bosses[i].et

			type_counts[et] = (type_counts[et] or 0) + 1
		end

		local type_seen = {}
		local scale_user = hd_gui.ui_scale_user or 1
		local w = hd_gui.design_resolution and hd_gui.design_resolution.width or 1280
		local h = hd_gui.design_resolution and hd_gui.design_resolution.height or 720
		local max_bars = math.min(#bosses, 3)

		hd_gui:move(Vector3.zero())
		hd_gui:set_ignore_position_scale(false)
		hd_gui:set_current_font("body")

		for i = 1, max_bars do
			local item = bosses[i]
			local ui_st = bs.ui_states[item.u]

			if not ui_st then
				ui_st = {}
				bs.ui_states[item.u] = ui_st
			end

			local y = (h - 60 - (i - 1) * 44) / scale_user
			local pos = Vector2(w * 0.5, y)
			local r = BOSS_TYPE_TO_RACE[item.et]
			local item_name = (r and bs.boss_names and bs.boss_names[r])
				or (r and localized_boss_name(r, bs.gl and bs.gl.seed, bs.gl and bs.gl.enemy, bs.boss_name))
				or base_name

			type_seen[item.et] = (type_seen[item.et] or 0) + 1

			local label = (type_counts[item.et] or 0) > 1 and string.format("%s #%d", item_name, type_seen[item.et]) or item_name

			if i == max_bars and #bosses > max_bars then
				label = string.format("%s (+%d)", label, #bosses - max_bars)
			end

			local half_w = nil
			local ui_scale = (type(hd_gui.ui_scale) == "number" and hd_gui.ui_scale > 0) and hd_gui.ui_scale or 1
			if type(hd_gui.get_text_extents) == "function" then
				local ok_e, tw = pcall(hd_gui.get_text_extents, hd_gui, label)
				if ok_e and type(tw) == "number" and tw == tw and tw > 0 then
					half_w = (tw * 0.5) / ui_scale
				end
			end
			if half_w == nil and type(Gui) == "table" and type(Gui.text_extents) == "function"
				and hd_gui.gui and type(hd_gui.current_font) == "table"
				and hd_gui.current_font.font and hd_gui.current_font.font_size then
				local fs = hd_gui.current_font.font_size * (hd_gui.ignore_size_scale and 1 or ui_scale)
				local ok_g, vmin, vmax = pcall(Gui.text_extents, hd_gui.gui, label, hd_gui.current_font.font, fs)
				if ok_g and vmin and vmax then
					local mid = (vmin.x + vmax.x) * 0.5
					if mid == mid then
						half_w = mid / ui_scale
					end
				end
			end
			if half_w == nil then
				half_w = #label * 4.5
			end

			hd_gui:text(label, Vector3(w * 0.5 - half_w, y - 16, 1), Color(255, 255, 220, 120))
			state.hud:draw_health_bar(dt or 0, hd_gui, ui_st, item.hs, pos, 1, "boss", true, nil, true)
		end
	end

	-- 小地图 Boss 图标（原版 icon_map_objective_boss_01，主客机可见；纯绘制不进 mission_manager，不影响任务目标和星级）
	local BOSS_MAP_ICON = "icon_map_objective_boss_01"
	local BOSS_MAP_FALLBACK = "icon_map_enemy_01"
	G.boss_map_clipped = G.boss_map_clipped or setmetatable({}, { __mode = "k" })

	local function boss_draw_map(hud, hud_info, map_hd_gui)
		if G.off or type(hud) ~= "table" or type(map_hd_gui) ~= "table" then
			return
		end

		local gl = hud.generated_level

		if type(gl) ~= "table" or not rawget(gl, "_hb_boss_invasion") then
			return
		end

		local em = hud.entity_manager

		if type(em) ~= "table" or type(em.get_slave_entities) ~= "function" then
			return
		end

		local enemies = em:get_slave_entities("enemy")

		if type(enemies) ~= "table" then
			return
		end

		local fade = (type(hud_info) == "table" and tonumber(hud_info.fade)) or 1

		if fade <= 0.01 then
			return
		end

		local zoom = (type(hud_info) == "table" and tonumber(hud_info.map_zoom)) or 1
		local ms = gl.map_size

		if not ms or not gl.width or not gl.height then
			return
		end

		local map_w = (ms.x or 1) * 48
		local map_h = (ms.y or 1) * 48

		if map_w <= 0 or map_h <= 0 then
			return
		end

		if not G.boss_map_clipped[map_hd_gui] and type(map_hd_gui.add_clippable_materials) == "function" then
			G.boss_map_clipped[map_hd_gui] = true
			pcall(map_hd_gui.add_clippable_materials, map_hd_gui, BOSS_MAP_ICON)
		end

		local scale = math.min(350 / map_w, 350 / map_h) * zoom
		local rot = Quaternion(Vector3(0, 0, -1), math.rad(-45))
		local base_sz = (rawget(_G, "IS_PSVITA") and not rawget(_G, "IS_PSTV")) and 64 or 34
		local t = Application.time_since_launch()
		local pulse = 0.5 + 0.5 * math.sin(t * 5)
		local ring_sz = base_sz * (1.15 + 0.35 * pulse)

		for u, data in pairs(enemies) do
			local et = type(data) == "table" and type(data.settings) == "table"
				and type(data.settings.enemy_info) == "table" and data.settings.enemy_info.enemy_type

			if et and BOSS_TYPES[et] and Unit.alive(u) then
				local hs = EntityAux.state(u, "health")

				if hs and not hs.is_dead then
					local wp = Unit.world_position(u, 0)
					local rel = Vector3(wp.x - gl.width * 0.5 * 24, wp.y - gl.height * 0.5 * 24, 0)
					local mp = Quaternion.rotate(rot, rel)
					local px, py = mp.x * scale * 2, mp.y * scale * 2

					pcall(map_hd_gui.image, map_hd_gui, "map_marker_ping",
						Vector3(px - ring_sz * 0.5, py - ring_sz * 0.5, 8.5),
						Vector2(ring_sz, ring_sz), Color(math.floor(170 * fade * (1 - 0.4 * pulse)), 255, 65, 50))

					local ok_ic = pcall(map_hd_gui.image, map_hd_gui, BOSS_MAP_ICON,
						Vector3(px - base_sz * 0.5, py - base_sz * 0.5, 9),
						Vector2(base_sz, base_sz), Color(math.floor(255 * fade), 255, 75, 55))

					if not ok_ic then
						pcall(map_hd_gui.image, map_hd_gui, BOSS_MAP_FALLBACK,
							Vector3(px - base_sz * 0.4, py - base_sz * 0.4, 9),
							Vector2(base_sz * 0.8, base_sz * 0.8), Color(math.floor(255 * fade), 255, 55, 45))
					end
				end
			end
		end
	end

	local function wrap_boss_map(hud_cls)
		local orig = type(hud_cls) == "table" and rawget(hud_cls, "draw_map")

		if type(orig) ~= "function" or rawget(hud_cls, "_hb_play_boss_map") then
			return
		end

		hud_cls.draw_map = function(self, dt, avatar_unit, hud_info, map_hd_gui, player_idx, ...)
			local r = { orig(self, dt, avatar_unit, hud_info, map_hd_gui, player_idx, ...) }

			pcall(boss_draw_map, self, hud_info, map_hd_gui)

			return unpack(r)
		end
		hud_cls._hb_play_boss_map = true
	end

	-- 右上角 Tab 任务列表下方绘制 Boss 入侵计数行（纯绘制不入 mission_manager.objectives，不影响星级/撤离；
	-- 与原版 MissionManager.draw_objective_list / 杀怪 180 任务共享完全一致的图标、复选框、字体、右对齐计数与淡入淡出）
	function CMOD.boss_hud_state()
		if G.off or is_replaying() then
			return nil
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = (type(sm) == "table" and sm.current_state_name == "game") and sm.state or nil
		local gl = type(st) == "table" and st.generated_level or nil

		if type(gl) ~= "table" or not rawget(gl, "_hb_boss_invasion") then
			return nil
		end

		local bs = G.boss

		if type(bs) == "table" and bs.active_host == true and bs.gl == gl then
			if bs.on_demand_only == true then
				return nil
			end

			if bs.rush == true then
				if (bs.spawned or 0) == 0 then
					return "ri", math.floor(math.max(0, math.min(8, tonumber(bs.rush_init_t) or 0))), 8, 0
				end

				return "r", tonumber(bs.spawned) or 0, tonumber(bs.alive_bosses) or 0, tonumber(bs.spawned) or 0
			elseif bs.trigger == "timer" then
				local target = math.max(1, math.floor(tonumber(bs.interval) or 180))
				local cur = math.max(0, math.min(target, math.floor(tonumber(bs.timer_acc) or 0)))

				if (bs.pending or 0) > 0 and bs.boss_max and (bs.alive_bosses or 0) >= bs.boss_max then
					cur = target
				end

				return "t", cur, target, tonumber(bs.spawned) or 0
			else
				local step = math.max(1, math.floor(tonumber(bs.kill_step) or BOSS_KILL_STEP))
				local base = (tonumber(bs.next_kill) or step) - step
				local cur = math.max(0, math.floor((tonumber(bs.kills) or 0) - base))

				if (bs.pending or 0) > 0 and bs.boss_max and (bs.alive_bosses or 0) >= bs.boss_max then
					cur = step
				elseif cur > step then
					cur = step
				end

				return "k", cur, step, tonumber(bs.spawned) or 0
			end
		end

		local hs = G.host_boss_hud

		if type(hs) == "string" and hs ~= "" then
			local mode, c, t, sp = hs:match("^([a-z]+):(%d+):(%d+):(%d+)$")

			if mode then
				return mode, tonumber(c) or 0, tonumber(t) or 1, tonumber(sp) or 0
			end
		end

		return nil
	end

	function CMOD.boss_hud_encode()
		local mode, cur, target, spawned = CMOD.boss_hud_state()

		if not mode then
			return ""
		end

		return string.format("%s:%d:%d:%d", mode, math.floor(cur or 0), math.floor(target or 0), math.floor(spawned or 0))
	end

	function CMOD.boss_hud_wave_changed(a, b)
		if type(a) ~= "string" or type(b) ~= "string" then
			return a ~= b
		end

		local ma, _, _, sa = a:match("^([a-z]+):(%d+):(%d+):(%d+)$")
		local mb, _, _, sb = b:match("^([a-z]+):(%d+):(%d+):(%d+)$")

		return ma ~= mb or sa ~= sb
	end

	function CMOD.objective_title_for_measure(mm, obj)
		local name = type(obj) == "table" and obj.name
		local lm = rawget(_G, "LocalizationManager")

		if type(name) ~= "string" or type(lm) ~= "table" then
			return tostring(name or "")
		end

		if name == "mission_objective_exterminate" or name == "mission_objective_genocide" then
			local upath = (name == "mission_objective_exterminate")
				and "gameobjects_spec/generic_marker_exterminate"
				or "gameobjects_spec/generic_marker_genocide"
			local lsm = rawget(_G, "LuaSettingsManager")
			local ds = rawget(_G, "DifficultySettings")

			if type(lsm) == "table" and type(lsm.get_settings_by_unit_path) == "function"
					and type(ds) == "table" and type(ds.get_lookup_mission_params) == "function"
					and type(lm.string_format) == "function" then
				local ok_s, stg = pcall(lsm.get_settings_by_unit_path, lsm, upath)
				local ok_p, mp = pcall(ds.get_lookup_mission_params, mm.mission_seed)
				local et = ok_s and type(stg) == "table" and type(stg.objective_info) == "table" and stg.objective_info.enemies_to_kill
				local amt = (type(et) == "table" and ok_p and type(mp) == "table" and et[mp.enemy]) and et[mp.enemy][mp.difficulty]

				if amt ~= nil then
					local ok_f, txt = pcall(lm.string_format, lm, name, "#AMOUNT", amt)

					if ok_f and type(txt) == "string" then
						return txt
					end
				end
			end
		elseif name == "mission_objective_boss" then
			local bu = rawget(_G, "BossUtility")

			if type(bu) == "table" and type(bu.get_boss_name) == "function" and type(lm.string_format) == "function" then
				local ok_b, bn = pcall(bu.get_boss_name, mm.mission_seed)

				if ok_b and type(bn) == "string" then
					local ok_f, txt = pcall(lm.string_format, lm, "boss_mission", "#BOSS_NAME", bn)

					if ok_f and type(txt) == "string" then
						return txt
					end
				end
			end
		end

		if type(lm.string) == "function" then
			local ok_t, txt = pcall(lm.string, lm, name)

			if ok_t and type(txt) == "string" then
				return txt
			end
		end

		return name
	end

	function CMOD.boss_draw_objective_row(mm, hd_gui)
		if G.off or is_replaying() or type(mm) ~= "table" or type(hd_gui) ~= "table" then
			return
		end

		if (mm.objectives_done_info and #mm.objectives_done_info > 0) or mm.extraction_done then
			return
		end

		if not mm.display_objectives or (tonumber(mm.display_objectives_timer) or 0) <= 0 then
			return
		end

		local mode, cur, target, spawned = CMOD.boss_hud_state()

		if not mode then
			return
		end

		local tw = rawget(_G, "Tweener")
		local smooth = (type(tw) == "table" and type(tw.smootherstep_x3) == "function") and tw.smootherstep_x3 or nil
		local t_rem = tonumber(mm.display_objectives_timer) or 0
		local a0 = (t_rem < 1) and (smooth and smooth(math.max(0, t_rem)) or math.max(0, t_rem)) or 1
		local hid = math.max(0, math.min(1, tonumber(mm.objectives_list_hidden_amount) or 0))
		local a1 = smooth and smooth(1 - hid) or (1 - hid)
		local alpha = a0 * a1

		if alpha <= 0.01 then
			return
		end

		local hs = rawget(_G, "HudSettings")
		local ol = type(hs) == "table" and type(hs.settings) == "table" and hs.settings.objective_list
		local v3a = rawget(_G, "Vector3Aux")
		local v2a = rawget(_G, "Vector2Aux")
		local dr = hd_gui.design_resolution

		if type(ol) ~= "table" or type(v3a) ~= "table" or type(v2a) ~= "table" or type(dr) ~= "table" then
			return
		end

		local margin = v3a.unbox(ol.margin)
		local cb_pos = v3a.unbox(ol.checkbox_icon.position)
		local cb_size = v2a.unbox(ol.checkbox_icon.size)
		local name_pos = v2a.unbox(ol.objective_name_text.position)
		local comp_pos = v2a.unbox(ol.objectives_completed_text.position)
		local icon_pos = v2a.unbox(ol.objective_icon.position)
		local icon_size = v2a.unbox(ol.objective_icon.size)
		local spacing = tonumber(ol.spacing) or 32
		local ui_scale = tonumber(hd_gui.ui_scale_user) or 1
		local origin = Vector3(
			(dr.width or 1280) + 800 * (1 - ui_scale) + (margin.x or 0),
			(dr.height or 720) + 800 * (1 - ui_scale) + (margin.y or 0),
			margin.z or 0
		)

		local fs_tbl = rawget(_G, "FontSettings")
		local body_fs = (type(fs_tbl) == "table" and type(fs_tbl.fonts) == "table" and type(fs_tbl.fonts.body) == "table"
			and tonumber(fs_tbl.fonts.body.font_size)) or 20
		local has_ext = type(hd_gui.get_text_extents) == "function"
		local has_box_h = type(hd_gui.get_text_box_height) == "function"
		local has_ign_sz = type(hd_gui.set_ignore_size_scale) == "function"

		hd_gui:set_ignore_position_scale(false)
		hd_gui:move(origin)
		hd_gui:set_current_font("body")

		-- 与原版 MissionManager.draw_objective_list 完全一致地累计每条任务（含多行换行）的垂直步进
		local y_off = 0
		local objs = mm.objectives

		if type(objs) == "table" then
			for i = 1, #objs do
				local obj = objs[i]
				local extra_h = 0

				if type(obj) == "table" and has_ext then
					local title_s = CMOD.objective_title_for_measure(mm, obj)
					local cnt_s = ""

					if type(obj.params) == "table" and obj.params[1] ~= nil and obj.params[2] ~= nil then
						cnt_s = string.format("%d/%d", obj.params[1], obj.params[2])
					end

					if has_ign_sz then hd_gui:set_ignore_size_scale(true) end
					local w_cnt = hd_gui:get_text_extents(cnt_s)
					local w_ttl = hd_gui:get_text_extents(title_s)
					if has_ign_sz then hd_gui:set_ignore_size_scale(false) end
					w_cnt = tonumber(w_cnt) or 0
					w_ttl = tonumber(w_ttl) or 0

					local right_x = (type(obj.params) == "table" and (tonumber(obj.params[2]) or 0) > 1)
						and ((comp_pos.x or 0) - w_cnt - 10) or 0

					if w_ttl > (right_x - (name_pos.x or -250)) and has_box_h then
						local avail_w = (comp_pos.x or 0) - (name_pos.x or -250) - w_cnt - 10

						if avail_w > 10 then
							if has_ign_sz then hd_gui:set_ignore_size_scale(true) end
							local bh = hd_gui:get_text_box_height(title_s, avail_w)
							if has_ign_sz then hd_gui:set_ignore_size_scale(false) end
							bh = tonumber(bh) or body_fs

							if bh > body_fs then
								extra_h = bh - body_fs
							end
						end
					end
				end

				y_off = y_off - (spacing + extra_h)
			end
		end

		local boot = rawget(_G, "Boot")
		local lang = type(boot) == "table" and boot.language or nil
		local title, count_str

		if mode == "r" or mode == "ri" then
			title = (lang == "chs") and "Boss连战" or ((lang == "ch") and "Boss連戰" or "Boss Rush")
			count_str = (mode == "ri") and string.format("%d/%ds", cur, target) or string.format("#%d", cur)
		elseif mode == "t" then
			title = (lang == "chs" or lang == "ch") and "Boss入侵" or "Boss Invasion"
			count_str = string.format("%d/%ds", cur, target)
		else
			title = (lang == "chs" or lang == "ch") and "Boss入侵" or "Boss Invasion"
			count_str = string.format("%d/%d", cur, target)
		end

		local w_count, w_title = 0, 0

		if has_ext then
			if has_ign_sz then hd_gui:set_ignore_size_scale(true) end
			local rc = hd_gui:get_text_extents(count_str)
			local rt = hd_gui:get_text_extents(title)
			if has_ign_sz then hd_gui:set_ignore_size_scale(false) end
			w_count = tonumber(rc) or 0
			w_title = tonumber(rt) or 0
		end

		local col = Color(math.floor(255 * alpha), 255, 255, 255)
		local cb_v = Vector3(cb_pos.x or -270, (cb_pos.y or -2) + y_off, cb_pos.z or 1)
		local nm_v = Vector3(name_pos.x or -250, (name_pos.y or 0) + y_off, name_pos.z or 1)
		local ic_v = Vector3(icon_pos.x or -310, (icon_pos.y or -10) + y_off, icon_pos.z or 1)
		local cp_v = Vector3((comp_pos.x or 0) - w_count, (comp_pos.y or 0) + y_off, comp_pos.z or 1)

		-- 1) 复选框（与原版进行中任务一致）
		if type(hd_gui.image) == "function" then
			pcall(hd_gui.image, hd_gui, "checkbox_01", cb_v, cb_size, col)
		end

		-- 2) 任务名（过长自动走 text_box 防与右侧计数重叠）
		local max_title_w = (comp_pos.x or 0) - (name_pos.x or -250) - w_count - 10

		if w_title > max_title_w and max_title_w > 20 and type(hd_gui.text_box) == "function" then
			hd_gui:text_box(title, nm_v, max_title_w, col)
		else
			hd_gui:text(title, nm_v, col)
		end

		-- 3) 左侧 Boss 任务图标
		if type(hd_gui.image) == "function" then
			local ok_ic = pcall(hd_gui.image, hd_gui, CMOD.BOSS_HUD_ICON, ic_v, icon_size, col)

			if not ok_ic then
				pcall(hd_gui.image, hd_gui, CMOD.BOSS_HUD_ICON_FALLBACK, ic_v, icon_size, col)
			end
		end

		-- 4) 右对齐计数（同杀怪 180 任务的 %d/%d 样式）
		hd_gui:text(count_str, cp_v, col)

		hd_gui:set_ignore_position_scale(false)
		hd_gui:move(Vector3.zero())
	end

	function CMOD.wrap_boss_objective_list(mm_cls)
		local orig = type(mm_cls) == "table" and rawget(mm_cls, "draw_objective_list")

		if type(orig) ~= "function" or rawget(mm_cls, "_hb_play_boss_objlist") then
			return
		end

		mm_cls.draw_objective_list = function(self, hd_gui, dt)
			local r = orig(self, hd_gui, dt)

			if not G.off and (G.boss ~= nil or G.host_boss_hud ~= nil) then
				pcall(CMOD.boss_draw_objective_row, self, hd_gui)
			end

			return r
		end
		mm_cls._hb_play_boss_objlist = true
	end

	local function boss_update(state, dt)
		local gl = type(state) == "table" and state.generated_level or nil

		if G.off or is_replaying() or type(gl) ~= "table" or not rawget(gl, "_hb_boss_invasion") then
			if G.boss then
				boss_reset()
			end

			return
		end

		local bs = G.boss

		if type(bs) ~= "table" or bs.gl ~= gl then
			boss_reset()

			local bname = nil
			local bu = rawget(_G, "BossUtility")

			if type(bu) == "table" and type(bu.get_boss_name) == "function" and gl.seed then
				local ok_n, nm = pcall(bu.get_boss_name, gl.seed)

				if ok_n and type(nm) == "string" and nm ~= "" then
					bname = nm
				end
			end

			local cm = rawget(_G, "CustomModifiersMod")
			local bp = (type(cm) == "table" and type(cm.boss_params) == "function") and cm.boss_params() or nil
			local kill_step = (type(bp) == "table" and type(bp.kills) == "number" and bp.kills >= 10) and bp.kills or BOSS_KILL_STEP
			local brace = rawget(gl, "_hb_boss_race") or gl.enemy

			local boss_names = {
				bugs = localized_boss_name("bugs", gl.seed, gl.enemy, bname),
				cyborgs = localized_boss_name("cyborgs", gl.seed, gl.enemy, bname),
				illuminates = localized_boss_name("illuminates", gl.seed, gl.enemy, bname)
			}

			bs = {
				gl = gl,
				enemy = brace,
				pkg = rawget(gl, "_hb_boss_pkg"),
				boss_entries = rawget(gl, "_hb_boss_pkgs"),
				boss_bag = {},
				last_boss_race = nil,
				boss_name = boss_names[brace] or bname,
				boss_names = boss_names,
				kills = 0,
				next_kill = kill_step,
				kill_step = kill_step,
				trigger = (type(bp) == "table" and bp.trigger) or "kills",
				rush = (type(bp) == "table" and bp.rush == true) or false,
				hp_mult = (type(bp) == "table" and type(bp.hp) == "number" and bp.hp) or BOSS_DEFAULT_HP_MULT,
				on_demand_only = rawget(gl, "_hb_boss_ondemand") == true,
				pending = 0,
				spawned = 0,
				retry = 0,
				active_host = false,
				counted = {},
				ui_states = {},
				hp_pending = {},
				hud_id = nil,
				hud_ref = nil
			}
			G.boss = bs
		end

		if not bs.hud_id and type(state.hud) == "table" and type(state.hud.register_plugin) == "function" then
			local ok_reg, hid = pcall(state.hud.register_plugin, state.hud, function(hd_gui, hdt)
				pcall(boss_draw_hud, state, bs, hd_gui, hdt)
			end)

			if ok_reg and hid then
				bs.hud_id = hid
				bs.hud_ref = state.hud
			end
		end

		local is_host = state.is_server == true and CMOD.boss_host_ok()

		bs.active_host = is_host

		if not is_host then
			return
		end

		-- V1.20.0：同步自定义 Boss 参数（触发模式 / 血量倍率 / 连战 / 同场上限）
		local cm_b = rawget(_G, "CustomModifiersMod")
		local bp = (type(cm_b) == "table" and type(cm_b.boss_params) == "function") and cm_b.boss_params() or nil

		if type(bp) == "table" then
			bs.trigger = bp.trigger or "kills"
			bs.rush = bp.rush == true
			bs.hp_mult = type(bp.hp) == "number" and bp.hp or BOSS_DEFAULT_HP_MULT
			bs.interval = (type(bp.interval) == "number" and bp.interval >= 20) and bp.interval or 180
			bs.boss_max = bp.max
			local want_step = (type(bp.kills) == "number" and bp.kills >= 10) and bp.kills or BOSS_KILL_STEP
			if want_step ~= bs.kill_step then
				local prev_base = (bs.next_kill or bs.kill_step or BOSS_KILL_STEP) - (bs.kill_step or BOSS_KILL_STEP)
				bs.kill_step = want_step
				bs.next_kill = math.max(prev_base + want_step, (bs.kills or 0) + 1)
			end
			bs.on_demand_only = false
		else
			bs.trigger = "kills"
			bs.rush = false
			bs.hp_mult = BOSS_DEFAULT_HP_MULT
			bs.interval = 180
			bs.boss_max = nil
			if bs.kill_step ~= BOSS_KILL_STEP then
				local prev_base = (bs.next_kill or bs.kill_step or BOSS_KILL_STEP) - (bs.kill_step or BOSS_KILL_STEP)
				bs.kill_step = BOSS_KILL_STEP
				bs.next_kill = math.max(prev_base + BOSS_KILL_STEP, (bs.kills or 0) + 1)
			end
		end

		-- 补设延迟初始化健康组件的 Boss 血量倍率
		if type(bs.hp_pending) == "table" and next(bs.hp_pending) ~= nil then
			for bu, mult in pairs(bs.hp_pending) do
				if not Unit.alive(bu) then
					bs.hp_pending[bu] = nil
				else
					local hs = EntityAux.state(bu, "health")

					if type(hs) == "table" and type(hs.max_hitpoints) == "number" and hs.max_hitpoints > 0 then
						local new_max = math.max(1, math.floor(hs.max_hitpoints * mult + 0.5))
						local bus = rawget(_G, "HellBoxBus")

						if type(bus) == "table" and type(bus.hp_cap) == "function" then
							new_max = math.min(new_max, bus.hp_cap(bu))
						end

						hs.max_hitpoints = new_max
						hs.hitpoints = new_max
						pcall(EntityAux.queue_command_master, bu, "health", "set_hitpoints", new_max)
						bs.hp_pending[bu] = nil
					end
				end
			end
		end

		-- 补扫已死敌人（兜底覆盖客机击杀、坠崖死等未触发本机 on_killed 的情况，与 counted 共享去重表）
		if type(state.entity_manager) == "table" and type(state.entity_manager.get_slave_entities) == "function" then
			local enemies = state.entity_manager:get_slave_entities("enemy")

			if type(enemies) == "table" then
				for u in pairs(enemies) do
					if not bs.counted[u] then
						local hs = EntityAux.state(u, "health")

						if hs and (hs.is_dead or (type(hs.hitpoints) == "number" and hs.hitpoints <= (hs.constitution or 0))) then
							boss_record_kill(bs, u)
						end
					end
				end
			end
		end

		if bs.retry > 0 then
			bs.retry = bs.retry - (dt or 0)
		end

		-- V1.20.0：支持 Boss 定时触发 / Boss Rush 连战 / 同场上限（未开自定义 bp 时恢复 V1.19.7 不限同场上限）
		local boss_max = (type(bp) == "table" and bp.max) or nil
		local alive_bosses = 0
		if type(state.entity_manager) == "table" and type(state.entity_manager.get_slave_entities) == "function" then
			local enemies = state.entity_manager:get_slave_entities("enemy") or {}
			for u, data in pairs(enemies) do
				local et = type(data) == "table" and type(data.settings) == "table"
					and type(data.settings.enemy_info) == "table" and data.settings.enemy_info.enemy_type
				if et and BOSS_TYPES[et] and Unit.alive(u) then
					local hs = EntityAux.state(u, "health")
					if hs and not hs.is_dead then
						alive_bosses = alive_bosses + 1
					end
				end
			end
		end
		bs.alive_bosses = alive_bosses
		if type(bp) == "table" and bp.trigger == "timer" and not bp.rush then
			bs.timer_acc = (bs.timer_acc or 0) + (dt or 0)
			if bs.timer_acc >= (bp.interval or 180) then
				bs.timer_acc = 0
				if not boss_max or alive_bosses + bs.pending < boss_max then
					bs.pending = bs.pending + 1
				end
			end
		end
		if type(bp) == "table" and bp.rush then
			if (bs.spawned or 0) > 0 and alive_bosses == 0 and bs.pending == 0 then
				bs.pending = 1
			elseif (bs.spawned or 0) == 0 and bs.pending == 0 and (bs.rush_init_t or 0) >= 8 then
				bs.pending = 1
			else
				bs.rush_init_t = (bs.rush_init_t or 0) + (dt or 0)
			end
		end

		if bs.pending > 0 and bs.retry <= 0 and (not boss_max or alive_bosses < boss_max) then
			if spawn_invaded_boss(state, bs) then
				bs.pending = bs.pending - 1
				bs.retry = 2.0
			else
				bs.retry = 1.5
			end
		end

		pcall(boss_ai_tick, state, bs, dt)
	end

	local function events_update(state, dt)
		drop_update(state, dt)
		pcall(boss_update, state, dt)

		local ev = event_wanted(state)

		if ev ~= G.mgr_event or state ~= G.mgr_state then
			stop_events(state == G.mgr_state)

			if ev then
				local mi = ProvinggroundsSettings.get_flat_sub_modifier_index_from_name(ev)
				local seed = ProvinggroundsSettings.modulate_seed_flat_indicies(0, 0, mi - 1)

				G.mgr = ProvingGroundsModifiersManager(seed, state.entity_spawner, state.entity_manager, state.world_proxy)
				G.mgr_state = state
				G.mgr_event = ev
			end
		end

		if G.mgr then
			local units = players_avatars(state)

			if #units > 0 then
				local target = G.target or {}

				G.target = target

				for k in pairs(target) do
					target[k] = nil
				end

				target[units[math.random(#units)]] = true

				G.mgr:update(dt, target)
			end
		end
	end

	local function surprise_update(state)
		local c = eff()
		local on = c.custom and c.cond == "reload_surprise" and not state.provinggrounds_seed

		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:owned() and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "character") then
				local st = EntityAux.state_master(unit, "character")

				if st then
					if on and not st.reload_surprise then
						st.item_upgrades = st.item_upgrades or SaveManager:user_get("item_upgrades", UserManager:get_user_id(0))
						st.reload_surprise = true
						st.hellbox_surprise = true
					elseif not on and st.hellbox_surprise then
						st.reload_surprise = false
						st.hellbox_surprise = nil
					end
				end
			end
		end
	end

	-- ------------------------------------------------------------ 装了才有的事件（临时给 provinggrounds_params）
	local SELF_EVENTS = { marksman = true, super_boots = true, what_goes_around = true,
		get_ammo_from_hits_double_reload_time = true, sidearm_saber = true, better_loadout = true }
	local FAKE = {}

	for name in pairs(SELF_EVENTS) do
		FAKE[name] = { sub_modifier = name }
	end

	local function self_on(name)
		local c = eff()

		return c.custom and c.events and c.events[name] or false
	end

	-- 供外部模块（better_loadout_menu / better_perks / better_gear）查询「更好的战略配备」是否开启
	function G.is_better_loadout()
		local c = eff()

		return c.custom == true and type(c.events) == "table" and c.events.better_loadout == true
	end

	-- 2026-12-03：供 HellBoxFollow 在当房主时读取本机分头行动开关（任务中沿用 G.frozen，下一关生效）
	function G.own_split_on()
		if G.off then
			return false
		end

		local c = live()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if type(sm) == "table" and sm.current_state_name == "game" and type(sm.state) == "table"
			and G.frozen and G.frozen.gl == sm.state.generated_level then
			c = G.frozen
		end

		return c.custom == true and type(c.events) == "table" and c.events.split == true
	end

	-- 2026-12-04：供 HellBoxRoomGate.hex_room() 判断本机（房主）这一关实际是否开了玩法自定义项
	function G.hex_play()
		if G.off then
			return false
		end

		local c = live()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if type(sm) == "table" and sm.current_state_name == "game" and type(sm.state) == "table"
			and G.frozen and G.frozen.gl == sm.state.generated_level then
			c = G.frozen
		end

		return c.custom == true and ((type(c.events) == "table" and next(c.events) ~= nil) or (c.env or "") ~= "" or (c.cond or "") ~= "")
	end

	-- 2026-12-02 用户定：分屏改成玩法「修正参数」里的「分头行动」，跟随房主（客机自己开不了）。
	-- 2026-12-03：改走 HellBoxFollow.get("split", ...)；若房主是老版 HellBox（没发 hellbox_follow），退回读 hellbox_play 里的 split。
	function G.split_on()
		if G.off then
			return false
		end

		local own = G.own_split_on()
		local fl = rawget(_G, "HellBoxFollow")

		if type(fl) == "table" and type(fl.get) == "function" then
			local v, from_host = fl.get("split", own)

			if from_host then
				return v == true
			end
		end

		local c = eff()

		return c.custom == true and type(c.events) == "table" and c.events.split == true
	end

	-- 2026-12-02 鬼城三盏灯跟随房主：hellbox_drone_light.lua 每帧问这里，返回和 hop.txt 一样键名的表。
	-- 当客机时用房主广播的（房主是旧版、没有这段 = 默认 80 / 30 / 100）；房主 / 一个人 / 没进房间 = 自己的。
	function G.light_config()
		local l

		local gate = rawget(_G, "HellBoxRoomGate")
		local plain = G.role == "guest" and type(gate) == "table" and type(gate.plain_guest) == "function"
			and select(2, pcall(gate.plain_guest)) == true

		if G.off or plain then
			-- 2026-12-04：普通房间客机（房主没装 / 关了 HellBox）三盏灯也按原版
			l = { 0, 0, 0 }
		elseif G.role == "guest" and not is_replaying() then
			l = (G.eff and G.eff.lights) or { 80, 30, 100 }
		elseif G.role == "host" and G.inherit_on and not is_replaying()
			and type((G.frozen and G.frozen.lights) or (G.inherit_play and G.inherit_play.lights)) == "table" then
			-- 批次 0d：这一局中途换我当房主，鬼城灯照老房主的
			l = (G.frozen and G.frozen.lights) or G.inherit_play.lights
		else
			l = own_lights()
		end

		local out = {}

		for i, k in ipairs(LIGHT_KEYS) do
			local v = tonumber(l[i]) or 0

			out[k[1]] = v > 0 and "1" or "0"
			out[k[2]] = tostring(v > 0 and v or k[3])
		end

		return out
	end

	function G.is_better_loadout_live()
		local c = live()

		return c.custom == true and type(c.events) == "table" and c.events.better_loadout == true
	end

	local function with_fake(gl, name, fn, ...)
		if type(gl) ~= "table" or gl.provinggrounds_params ~= nil or not name then
			return fn(...)
		end

		gl.provinggrounds_params = FAKE[name]

		local r = { pcall(fn, ...) }

		gl.provinggrounds_params = nil

		if not r[1] then
			error(r[2], 0)
		end

		return unpack(r, 2)
	end

	local function ctx_level(self)
		local cc = rawget(self, "creation_context") or self.creation_context

		return type(cc) == "table" and cc.generated_level or nil
	end

	-- cls[method] 包一层：pick(self) 返回这一下要假装的名字（nil = 不假装），level(self) 返回 generated_level
	local function wrap(cls, method, pick, level)
		local orig = type(cls) == "table" and rawget(cls, method)
		local mark = "_hb_play_" .. method

		if type(orig) ~= "function" or rawget(cls, mark) then
			return
		end

		cls[method] = function(self, ...)
			local name = pick(self)

			if not name then
				return orig(self, ...)
			end

			return with_fake(level(self), name, orig, self, ...)
		end
		cls[mark] = true
	end

	local function pick_marksman()
		return self_on("marksman") and "marksman" or nil
	end

	local function pick_health()
		return self_on("what_goes_around") and "what_goes_around" or nil
	end

	local function pick_wga()
		return self_on("what_goes_around") and "what_goes_around" or nil
	end

	local function char_level(self)
		return rawget(self, "generated_level") or self.generated_level or ctx_level(self)
	end

	-- 打中回弹药：记下 Firearm / Flameweapon 的实例，开关时改标记（不是真训练场的实例才管）
	G.ammo_comps = G.ammo_comps or setmetatable({}, { __mode = "k" })

	local function wrap_ammo_init(cls)
		local orig = type(cls) == "table" and rawget(cls, "init")

		if type(orig) ~= "function" or rawget(cls, "_hb_play_init") then
			return
		end

		cls.init = function(self, ctx, ...)
			local r = { orig(self, ctx, ...) }

			if type(ctx) == "table" and not ctx.provinggrounds_seed then
				G.ammo_comps[self] = true

				if self_on("get_ammo_from_hits_double_reload_time") then
					self.get_ammo_from_hits_half_magazine = true
					self.hb_ammo = true
				end
			end

			return unpack(r)
		end
		cls._hb_play_init = true
	end

	local function ammo_update()
		local on = self_on("get_ammo_from_hits_double_reload_time")

		for comp in pairs(G.ammo_comps) do
			if on and not comp.get_ammo_from_hits_half_magazine then
				comp.get_ammo_from_hits_half_magazine = true
				comp.hb_ammo = true
			elseif not on and comp.hb_ammo then
				comp.get_ammo_from_hits_half_magazine = nil
				comp.hb_ammo = nil
			end
		end
	end

	-- 副武器换成军刀：每个潜兵单位（每条命一个）出生、配装发好后换一次，记在它的 character 状态上（hellbox_saber）；
	-- 之后手枪格再被别的东西换掉（比如以后加的功能）也不再换回。手里正拿着手枪就直接换到手上，否则军刀收起来、手里的不变。
	local SABER_PATH = "equipment/wep_saber_01"

	local function is_sword(unit)
		local ok, s = pcall(function()
			return LuaSettingsManager:get_settings_by_unit(unit)
		end)
		local wi = ok and type(s) == "table" and s.weapon_info

		return type(wi) == "table" and type(wi.attributes) == "table" and wi.attributes.sword == true
	end

	local function saber_update(state)
		if not self_on("sidearm_saber") or state.provinggrounds_seed then
			return
		end

		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:owned() and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "character")
				and EntityAux.has_component(unit, "inventory") then
				local st = EntityAux.state_master(unit, "character")
				local inv = EntityAux.state_master(unit, "inventory")
				local side = inv and inv.sidearm_weapon

				if st and not st.hellbox_saber and side and Unit.alive(side) then
					st.hellbox_saber = true

					if not is_sword(side) then
						EntityAux.queue_command_master(unit, "inventory", "set_weapon", {
							weapon_slot = "sidearm_weapon",
							weapon_path = SABER_PATH,
							upgrade_value = 0,
							ignore_set_ammo = true,
							ignore_auto_weapon_switch = inv.current_weapon ~= side
						})
						log("saber: sidearm -> " .. SABER_PATH)
					end
				end
			end
		end
	end

	-- 侦察兵（super_boots，2026-11-25 用户定）：自带心肺加速器（体力不消耗），但受到怪物的伤害 +50%。只管本机自己的潜兵。
	--   体力：照心肺加速器天赋（perk_settings perk_cardio）给 character 发 infinite_stamina = true；本来就有（带了天赋）就不动。
	--   伤害：照游戏原版侦察兵（health_component command_master 479 行，原版是 ×2）的位置，
	--     在本机潜兵挨怪打的那一下把 HealthComponent.calculate_damage 算出的伤害 ×1.5（见 wrap_boots_damage）。
	--   真训练场里不管：那里是游戏自己的侦察兵（跑快 40%、挨怪打翻倍）。
	local BOOTS_DAMAGE = 1.5

	local function boots_update(state)
		local on = self_on("super_boots") and not state.provinggrounds_seed
		local want_stamina = true

		if on then
			local cm = rawget(_G, "CustomModifiersMod")

			if type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("boots_on")
				and type(cm.param) == "function" then
				local sv = cm.param("boots_stamina", true)

				if sv == false or sv == 0 or sv == "0" then
					want_stamina = false
				end
			end
		end

		local stamina_on = on and want_stamina

		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:owned() and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "character") then
				local st = EntityAux.state_master(unit, "character")

				if st then
					if stamina_on and not st.infinite_stamina and not st.hellbox_cardio then
						st.hellbox_cardio = true
						EntityAux.queue_command_master(unit, "character", "infinite_stamina", true)
					elseif not stamina_on and st.hellbox_cardio then
						st.hellbox_cardio = nil
						EntityAux.queue_command_master(unit, "character", "infinite_stamina", false)
					end
				end
			end
		end
	end

	-- 本机潜兵挨怪打：通过 HellBoxBus 伤害总线在护甲之后乘以 1.5（或 CustomModifiersMod.boots_dmg_mult）
	local function boots_hit(state, unit, data)
		if not self_on("super_boots") or type(data) ~= "table" then
			return false
		end

		local gl = type(state) == "table" and state.generated_level or nil
		local pg = type(gl) == "table" and gl.provinggrounds_params

		if pg and FAKE[pg.sub_modifier] ~= pg then
			return false
		end

		local enemy = data.owner_unit

		return Unit.alive(unit) and EntityAux.owned(unit) and EntityAux.has_component(unit, "character")
			and enemy ~= nil and Unit.alive(enemy) and EntityAux.has_component(enemy, "enemy")
	end

	local function register_boots_bus()
		if G._boots_bus_registered then
			return
		end

		local bus = rawget(_G, "HellBoxBus")

		if type(bus) ~= "table" or type(bus.add) ~= "function" then
			return
		end

		bus.add("damage", "play_boots", function(state, victim, data, comp)
			if comp ~= "health" then
				return 1.0
			end

			local ok, hit = pcall(boots_hit, state, victim, data)

			if not (ok and hit) then
				return 1.0
			end

			local mult = BOOTS_DAMAGE
			local cm = rawget(_G, "CustomModifiersMod")

			if type(cm) == "table" and type(cm.param_on) == "function" and cm.param_on("boots_on")
				and type(cm.boots_dmg_mult) == "function" then
				local ok_m, v = pcall(cm.boots_dmg_mult)

				if ok_m and type(v) == "number" and v > 0 then
					mult = v
				end
			end

			return mult
		end, function()
			return self_on("super_boots") == true
		end)
		G._boots_bus_registered = true
	end

	-- 换弹惊喜（填弹惊喜）提箱子修复（合自 3374a08d）：原版 CharacterStateCarry 换弹不走 CharacterStateReload，
	-- 导致提箱子时副武器和单手主武器换弹完成都不会触发 reload_surprise 换枪。
	local function wrap_carry_surprise(csc)
		if type(csc) ~= "table" or rawget(csc, "_hb_play_carry_surprise") or type(csc.update) ~= "function" then
			return
		end

		local FILTER = {
			melee = "melee",
			support = "support",
			laserrifle = "laserrifle",
			arcrifle = "arcrifle"
		}

		local function pick_primary(upgrades, cur_path)
			local ls = rawget(_G, "LoadoutSettings")
			local lsm = rawget(_G, "LuaSettingsManager")

			if type(ls) == "table" and type(ls.primary_weapon) == "table"
				and type(ls.get_upgraded_primary_weapon) == "function"
				and type(lsm) == "table" and type(lsm.get_modified_settings) == "function" then
				local pool = {}

				for _, item in ipairs(ls.primary_weapon) do
					if not FILTER[item.group] and item.unit_path ~= cur_path then
						local upg = upgrades and upgrades[item.name] or 0
						local ok_u, upgraded = pcall(ls.get_upgraded_primary_weapon, item.name, upg)

						if ok_u and type(upgraded) == "table" and upgraded.unit_path then
							local ok_m, mod = pcall(lsm.get_modified_settings, lsm, upgraded.unit_path, upg)
							local attrs = ok_m and type(mod) == "table" and mod.weapon_info and mod.weapon_info.attributes

							if attrs and attrs.sidearm then
								pool[#pool + 1] = { w = upgraded, upg = upg, mod = mod }
							end
						end
					end
				end

				if #pool > 0 then
					local pick = pool[math.random(#pool)]

					return pick.w, pick.upg, pick.mod, true
				end
			end

			local pgc = rawget(_G, "ProvinggroundsConditions")
			local w, upg = pgc.get_random_upgraded_primary_weapon_by_filter(FILTER, upgrades, cur_path)
			local mod = lsm:get_modified_settings(w.unit_path, upg)
			local one_hand = type(mod) == "table" and mod.weapon_info and mod.weapon_info.attributes and mod.weapon_info.attributes.sidearm or false

			return w, upg, mod, one_hand
		end

		local function trigger_swap(unit, st, weapon)
			local lsm = rawget(_G, "LuaSettingsManager")
			local pgc = rawget(_G, "ProvinggroundsConditions")

			if type(lsm) ~= "table" or type(pgc) ~= "table" then
				return
			end

			if not weapon or (type(Unit) == "table" and type(Unit.alive) == "function" and not Unit.alive(weapon)) then
				return
			end

			local cfg = lsm:get_settings_by_unit(weapon)

			if type(cfg) ~= "table" or cfg.pickup_info then
				return
			end

			local cur_path = Unit.get_data(weapon, "settings_path")
			local w_st = EntityAux.state_master_interface(weapon, "weapon")
			local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state(unit, "inventory") or nil
			local slot = "primary_weapon"

			if inv and inv.sidearm_weapon == weapon then
				slot = "sidearm_weapon"
			elseif inv and inv.primary_weapon == weapon then
				slot = "primary_weapon"
			elseif w_st and w_st.weapon_info
				and ((w_st.attributes and w_st.attributes.sidearm) or (w_st.weapon_info.attributes and w_st.weapon_info.attributes.sidearm))
				and not (w_st.hud_info and w_st.hud_info.mag_icon and (string.find(w_st.hud_info.mag_icon, "machinegun") or string.find(w_st.hud_info.mag_icon, "shotgun"))) then
				slot = "sidearm_weapon"
			end

			local upgrades = st.item_upgrades

			if not upgrades and rawget(_G, "SaveManager") and rawget(_G, "UserManager") then
				local ok_u, u = pcall(function()
					return SaveManager:user_get("item_upgrades", UserManager:get_user_id(0))
				end)

				if ok_u then
					upgrades = u
					st.item_upgrades = u
				end
			end

			local picked, upg, mod, one_hand

			if slot == "primary_weapon" then
				picked, upg, mod, one_hand = pick_primary(upgrades, cur_path)
			else
				picked, upg = pgc.get_random_upgraded_sidearm_weapon(upgrades, cur_path)
				mod = lsm:get_modified_settings(picked.unit_path, upg)
				one_hand = true
			end

			if type(picked) ~= "table" or not picked.unit_path or type(mod) ~= "table" or not mod.weapon_info then
				return
			end

			local cmd = {
				infinite_mags = false,
				ignore_set_ammo = false,
				num_mags = 1,
				weapon_slot = slot,
				weapon_path = picked.unit_path,
				num_rounds = mod.weapon_info.magazine_capacity,
				upgrade_value = upg
			}

			if slot == "primary_weapon" and not one_hand then
				cmd.ignore_auto_weapon_switch = true
			end

			EntityAux.queue_command_master(unit, "inventory", "set_weapon", cmd)

			if cmd.ignore_auto_weapon_switch and inv and inv.sidearm_weapon and Unit.alive(inv.sidearm_weapon) then
				EntityAux.queue_command_master(unit, "inventory", "wield", { weapon = "sidearm_weapon" })
			end

			st.carry_is_switching_weapon = true
			st.carry_was_firing = false
			st.carry_was_aiming = false
		end

		local orig = csc.update

		csc.update = function(unit, ctx, dt, ext, ...)
			local st = type(ctx) == "table" and ctx.state or nil
			local weapon = st and st.current_weapon or nil
			local finishing = false

			if st and st.reload_surprise and st.carry_is_reloading and not st.is_dropping and not st.carry_is_map
				and weapon ~= nil and Unit.alive(weapon) then
				local ok_w, w_st = pcall(EntityAux.state_master_interface, weapon, "weapon")

				if ok_w and type(w_st) == "table" and not w_st.is_reloading then
					finishing = true
				end
			end

			local res = { orig(unit, ctx, dt, ext, ...) }

			if finishing and st and st.reload_surprise and st.carry_is_reloading == false
				and not st.carry_is_switching_weapon and st.current_weapon == weapon and Unit.alive(weapon) then
				local ok_s, err_s = pcall(trigger_swap, unit, st, weapon)

				if not ok_s then
					log("carry reload surprise error: " .. tostring(err_s))
				end
			end

			return unpack(res, 1, table.maxn(res))
		end
		csc._hb_play_carry_surprise = true
	end

	local function install_self_events()
		local fa, fl, bw = rawget(_G, "FirearmComponent"), rawget(_G, "FlameweaponComponent"), rawget(_G, "BeamweaponComponent")
		local ch, hc = rawget(_G, "CharacterComponent"), rawget(_G, "HealthComponent")

		wrap(fa, "reload_slave", pick_marksman, ctx_level)
		wrap(fa, "remake_raycast", pick_marksman, ctx_level)
		wrap(fl, "reload_slave", pick_marksman, ctx_level)
		wrap(bw, "reload_slave", pick_marksman, ctx_level)
		wrap(hc, "command_master", pick_health, ctx_level)
		wrap(hc, "filter_slave_command", pick_wga, ctx_level)
		register_boots_bus()
		wrap_ammo_init(fa)
		wrap_ammo_init(fl)
		wrap_carry_surprise(rawget(_G, "CharacterStateCarry"))
	end

	-- ------------------------------------------------------------ 环境：鬼城（V0.97 第 ③ 步）
	local function ghost_on(gl)
		local c = eff()

		return c.custom == true and c.env == GHOST and type(gl) == "table" and gl.provinggrounds_params == nil
			and type(gl.time_of_day) == "string" and gl.time_of_day ~= GHOST and type(gl.world_proxy) == "table"
	end

	-- 供 netrec.lua 在 StateGame.on_enter 写 .nrec 文件头时查询：这一局是否按 HellBox 鬼城开图
	local function will_ghost(params)
		if G.off or is_replaying() then
			return false
		end

		pcall(G.refresh_role)

		local c = live()

		return c.custom == true and c.env == GHOST
			and not (type(params) == "table" and params.provinggrounds_seed and params.provinggrounds_seed ~= 0)
	end

	-- 带 ghost_town 那套设置的配色（和 mod/ghost_shading.bin 一致，tools/ghost_shading.py 生成）
	local GHOST_SE = {}

	for _, n in ipairs({ "env_desert/shading_environment_01", "env_desert/shading_environment_02", "env_desert/shading_environment_03",
		"env_desert/shading_environment_bugs", "env_forest/shading_environment_01", "env_forest/shading_environment_02",
		"env_forest/shading_environment_03", "env_forest/shading_environment_illuminates", "env_snow/shading_environment_01",
		"env_snow/shading_environment_02", "env_snow/shading_environment_03", "env_snow/shading_environment_cyborgs",
		"env_lava/shading_environment_01", "env_lava/shading_environment_02", "env_lava/shading_environment_03",
		"env_city/shading_environment_01", "env_city/shading_environment_02", "env_city/shading_environment_03" }) do
		GHOST_SE[n] = true
	end

	-- 这一关能不能用真鬼城配色：HellBox 装核心时换好的地图包写在 ghost-maps.txt（mod/ghost_maps.py，一行「包名=文件名=大小」）；
	-- 这一关的地图包在里面、配色在 GHOST_SE 里、不改的教程 / 试炼场包都没加载（同名配色先加载的那份算数）才行
	local NO_GHOST_PKGS = { "resource_packages/tutorial", "env_provinggrounds/provinggrounds_bugs", "env_provinggrounds/provinggrounds_cyborgs",
		"env_provinggrounds/provinggrounds_illuminates", "env_provinggrounds/provinggrounds_genocide_map_bugs",
		"env_provinggrounds/provinggrounds_genocide_map_cyborgs", "env_provinggrounds/provinggrounds_genocide_map_illuminates" }

	-- 2026-11-20 HD1-036：配色改成补丁装法（<地图包>.patch_N），这一行多一个「=补丁编号」，第二行「contents=游戏 contents 目录/」。
	--   这里再核对一次文件：我们的补丁在、下面的编号一个不缺（缺了游戏读不到我们的）、上面没有别人的补丁
	--   （比如 Obsidian 后来部署的 Enhanced Visuals，它的配色会盖掉我们的、没有 ghost_town）→ 才算有，否则退回夜晚。
	local function file_there(path)
		local f = io.open(path, "rb")

		if f then
			f:close()

			return true
		end

		return false
	end

	local function ghost_maps_has(pkg)
		local d = dir()
		local f = d and type(pkg) == "string" and io.open(d .. "ghost-maps.txt", "rb")

		if not f then
			return false
		end

		local text = "\n" .. (f:read("*a") or "")

		f:close()

		local at = string.find(text, "\n" .. pkg .. "=", 1, true)

		if not at then
			return false
		end

		local line = string.match(text, "^\n[^\n]*", at) or ""
		local fn, slot = string.match(line, "=(%x+)=%d+=(%d+)")

		if not fn then
			return true -- 老装法（整份换过的包）：配色就在包里
		end

		local contents = string.match(text, "\ncontents=([^\r\n]*)")

		if not contents or contents == "" then
			return false
		end

		local base = contents .. fn .. ".patch_"

		for i = 0, tonumber(slot) do
			if not file_there(base .. i) then
				return false
			end
		end

		return not file_there(base .. (tonumber(slot) + 1))
	end

	local function real_ghost_ok(gl, se_name)
		if not (se_name and GHOST_SE[se_name] and ghost_maps_has(gl.environment_package_name)) then
			return false
		end

		local pm = rawget(_G, "Boot") and Boot.package_manager

		if type(pm) ~= "table" or type(pm.is_package_online) ~= "function" then
			return false
		end

		for _, name in ipairs(NO_GHOST_PKGS) do
			local ok, on = pcall(pm.is_package_online, pm, name)

			if not ok or on then
				return false
			end
		end

		return true
	end

	-- 2026-11-19 发行抢先版改（用户实测：房主开鬼城，没装 HellBox 的客机进来，加载地图时房主闪退）：
	--   以前是把时间段灯光那一套 object set 从名单里拿掉、不装。没装 HellBox 的客机照原版装了这一套，两边地图里的物体
	--   不一样多，联机按编号对物体就对不上（推断，原因没在实机上抓到）。
	--   现在照原版全装（物体和没装的人完全一样），装完再把这一套里的物体藏起来、灯关掉，画面上等于没装。
	--   LevelResource.unit_indices_in_object_set / Level.unit_by_index / Unit.num_lights / Unit.light / Light.set_enabled /
	--   Unit.set_unit_visibility 都在游戏程序里（helldivers.exe 里有这些名字）；哪一步不行就跳过（只是没那么黑），不会闪退。
	local function tod_sets(sets, tod)
		local out = {}

		for _, name in ipairs(type(sets) == "table" and sets or {}) do
			if type(name) == "string" and string.find(name, tod) then
				out[#out + 1] = name
			end
		end

		return out
	end

	local function hide_unit(u)
		local n = 0
		local ok_n, nl = pcall(Unit.num_lights, u)

		if ok_n and type(nl) == "number" then
			for i = 0, nl - 1 do
				local ok_l, light = pcall(Unit.light, u, i)

				if ok_l and light and pcall(Light.set_enabled, light, false) then
					n = n + 1
				end
			end
		end

		pcall(Unit.set_unit_visibility, u, false)

		-- 2026-11-20 HD1-035 蜜蜂灯：藏起来的带灯物体记下来，鬼城里给无人机借一盏（hellbox_drone_light.lua）
		if n > 0 then
			G.ghost_lamps = G.ghost_lamps or {}
			G.ghost_lamps[#G.ghost_lamps + 1] = u
		end

		return n
	end

	-- loaded = { {level, 资源名, {要藏的 set 名}} ... }；返回 (藏了几个物体, 关了几盏灯)
	local function hide_tod_units(loaded)
		local LR = rawget(_G, "LevelResource")
		local get = type(LR) == "table" and LR.unit_indices_in_object_set
		local units, lights = 0, 0

		G.ghost_lamps = {}

		if type(get) ~= "function" then
			return 0, 0
		end

		for _, it in ipairs(loaded) do
			for _, set in ipairs(it[3]) do
				local ok, idx = pcall(get, it[2], set)

				for _, i in ipairs(ok and type(idx) == "table" and idx or {}) do
					local ok_u, u = pcall(Level.unit_by_index, it[1], i)

					if ok_u and u and Unit.alive(u) then
						units = units + 1
						lights = lights + hide_unit(u)
					end
				end
			end
		end

		return units, lights
	end

	-- 供 custom_modifiers.lua 周期停电（blackout_interval）动态开关地图时间段灯光（整局鬼城时不干预）
	local function set_tod_lights_enabled(enabled)
		if G.frozen and G.frozen.env == GHOST then
			return false
		end

		if enabled then
			for _, it in ipairs(G.blackout_lights or {}) do
				if it.u and Unit.alive(it.u) and it.l then
					pcall(Light.set_enabled, it.l, true)
				end
			end

			for _, u in ipairs(G.blackout_units or {}) do
				if u and Unit.alive(u) then
					pcall(Unit.set_unit_visibility, u, true)
				end
			end

			G.blackout_lights = nil
			G.blackout_units = nil

			return true
		end

		local loaded = G.tod_loaded
		local LR = rawget(_G, "LevelResource")
		local get = type(LR) == "table" and LR.unit_indices_in_object_set

		if type(loaded) ~= "table" or #loaded == 0 or type(get) ~= "function" then
			return false
		end

		local saved_u, saved_l = {}, {}

		for _, it in ipairs(loaded) do
			for _, set in ipairs(it[3]) do
				local ok, idx = pcall(get, it[2], set)

				for _, i in ipairs(ok and type(idx) == "table" and idx or {}) do
					local ok_u, u = pcall(Level.unit_by_index, it[1], i)

					if ok_u and u and Unit.alive(u) then
						local ok_n, nl = pcall(Unit.num_lights, u)

						if ok_n and type(nl) == "number" then
							for li = 0, nl - 1 do
								local ok_l, light = pcall(Unit.light, u, li)

								if ok_l and light and pcall(Light.set_enabled, light, false) then
									saved_l[#saved_l + 1] = { u = u, l = light }
								end
							end
						end

						if pcall(Unit.set_unit_visibility, u, false) then
							saved_u[#saved_u + 1] = u
						end
					end
				end
			end
		end

		G.blackout_units = saved_u
		G.blackout_lights = saved_l

		return #saved_l > 0 or #saved_u > 0
	end

	local function wrap_spawn_levels(cls)
		local orig = type(cls) == "table" and rawget(cls, "spawn_levels")

		if type(orig) ~= "function" or rawget(cls, "_hb_play_spawn_levels") then
			return
		end

		cls.spawn_levels = function(self, ...)
			-- 客机：生成地图之前先读一次房主这一关的环境（地图每台电脑自己生成，之后再读就晚了）
			pcall(G.refresh_role)

			-- 这一关的设置在这里定下来（整关不变，见 snapshot 的说明）；env 先是「打算用的」，下面确定用上了才留着
			local snap = snapshot(live(), self)

			G.frozen = snap
			G.tod_loaded = {}
			G.blackout_units = nil
			G.blackout_lights = nil

			if not ghost_on(self) then
				snap.env = ""

				local wp, tod = self.world_proxy, self.time_of_day
				local had = type(wp) == "table" and rawget(wp, "load_level_with_object_sets") or nil
				local base = type(wp) == "table" and wp.load_level_with_object_sets or nil

				if type(base) ~= "function" then
					return orig(self, ...)
				end

				-- 轻量记下每块地图加载的时间段灯光物体，供周期停电（blackout_interval）开关灯，不改原版加载流程
				local loaded = {}
				local ok_set = pcall(function()
					rawset(wp, "load_level_with_object_sets", function(w, name, res, flag, sets, ...)
						local lr = { base(w, name, res, flag, sets, ...) }
						local hide = tod_sets(sets, tod)

						if lr[1] and #hide > 0 then
							loaded[#loaded + 1] = { lr[1], res, hide }
						end

						return unpack(lr)
					end)
				end)

				if not ok_set then
					return orig(self, ...)
				end

				local r = { pcall(orig, self, ...) }

				pcall(function()
					rawset(wp, "load_level_with_object_sets", had)
				end)

				if r[1] then
					G.tod_loaded = loaded

					return unpack(r, 2)
				end

				error(r[2], 0)
			end

			local wp, tod = self.world_proxy, self.time_of_day
			local saved_setting = self.shading_environment_setting
			local had = rawget(wp, "load_level_with_object_sets")
			local base = wp.load_level_with_object_sets

			if type(base) ~= "function" then
				snap.env = ""

				return orig(self, ...)
			end

			-- 照原样装（名单不改），记下每块地图装了哪几套时间段灯光，spawn_levels 跑完再藏（原版之后还会触发
			-- level_loaded 的 flow，可能再开灯，所以等它跑完）
			local loaded = {}
			local ok_set = pcall(function()
				rawset(wp, "load_level_with_object_sets", function(w, name, res, flag, sets, ...)
					local lr = { base(w, name, res, flag, sets, ...) }
					local hide = tod_sets(sets, tod)

					if lr[1] and #hide > 0 then
						loaded[#loaded + 1] = { lr[1], res, hide }
					end

					return unpack(lr)
				end)
			end)

			if not ok_set then
				snap.env = ""

				return orig(self, ...)
			end

			-- 天空 / 雾的配色名：真试炼场鬼城用 "ghost_town"，但那一套原版只在试炼场的配色（env_provinggrounds/）里有；
			-- 普通关卡的配色（env_desert/、env_forest/……）没有，设了引擎找不到直接闪退（2026-11-18 V0.98 实测）。
			-- 现在装核心时把 45 个地图包里的普通配色换成带 ghost_town 的（mod/ghost_maps.py、tools/ghost_shading.py）；
			-- 这一关对不上（包没换好、配色不在名单、教程 / 试炼场包开着）就退回 "night"，不冒闪退的险。
			local env = type(self.environment) == "table" and self.environment.path
			local se_name = type(env) == "string" and type(self.shading_environment) == "string" and (env .. self.shading_environment)
			local ok_real, real = pcall(real_ghost_ok, self, se_name)

			self.shading_environment_setting = (ok_real and real) and GHOST or "night"

			-- 2026-11-19 闪退探针（hb_probe.lua）：鬼城这几步记下来，闪退时看停在哪
			local probe = rawget(_G, "HellBoxProbe")

			if probe then
				probe("鬼城：配色 " .. tostring(self.shading_environment_setting) .. "，" .. tostring(G.role or "?"))
			end

			local r = { pcall(orig, self, ...) }

			pcall(function()
				rawset(wp, "load_level_with_object_sets", had)
			end)

			if r[1] then
				if probe then
					probe("鬼城：开始藏灯（" .. #loaded .. " 块地图）")
				end

				local ok_h, nu, nl = pcall(hide_tod_units, loaded)

				if probe then
					probe("鬼城：藏灯完成")
				end

				G.ghost_hidden = ok_h and { units = nu, lights = nl, levels = #loaded } or { error = tostring(nu) }

				if rawget(_G, "HellBoxLog") then
					HellBoxLog("hellbox_play", ok_h and string.format("ghost hide: %d levels, %d units, %d lights", #loaded, nu, nl)
						or ("ghost hide error: " .. tostring(nu)))
				end

				self.time_of_day = GHOST
				rawset(self, "_hb_ghost", true)
			else
				snap.env = ""
				self.shading_environment_setting = saved_setting
				error(r[2], 0)
			end

			return unpack(r, 2)
		end
		cls._hb_play_spawn_levels = true
	end

	-- ------------------------------------------------------------ 挂钩
	local function install()
		install_self_events()
		wrap_boss_kills(rawget(_G, "HealthComponent"))
		wrap_boss_level(rawget(_G, "GeneratedLevel"))
		wrap_boss_map(rawget(_G, "Hud"))
		CMOD.wrap_boss_objective_list(rawget(_G, "MissionManager"))
		wrap_spawn_levels(rawget(_G, "GeneratedLevel"))
		local game = rawget(_G, "StateGame")

		if type(game) == "table" and type(game.update) == "function" and G.game_class ~= game then
			G.game_class = game

			local orig = game.update

			game.update = function(self, dt, ...)
				local r1, r2 = orig(self, dt, ...)
				local ok, err = pcall(events_update, self, dt or 0)

				if not ok then
					G.errors = (G.errors or 0) + 1
					stop_events()

					if (G.errors or 0) < 5 then
						log(err)
					end
				end

				return r1, r2
			end
		end

		local menu = rawget(_G, "StateMenu")

		if type(menu) == "table" and type(menu.provinggrounds_request_completed) == "function" and G.menu_class ~= menu then
			G.menu_class = menu

			local orig = menu.provinggrounds_request_completed

			-- 服务器的训练场名单里没有我们拼的这一关：别让原版把它清掉、把人踢出菜单
			menu.provinggrounds_request_completed = function(self, ...)
				local t = SaveManager:get("selected_trial")

				if any_ours(t) then
					SaveManager:set("selected_trial", nil)

					local r = { pcall(orig, self, ...) }

					SaveManager:set("selected_trial", t)

					if not r[1] then
						error(r[2], 0)
					end

					return unpack(r, 2)
				end

				return orig(self, ...)
			end
		end
	end

	local function tick()
		-- 2026-12-10 性能：tick 每 0.5 秒一次，play.txt 改为每秒读一次（隔一次 tick 读），且错峰：
		-- 这一帧 IO 名额被别的模块占了就下一次 tick 再读（HellBoxFrame.io_claim，hellbox_alive.lua）
		G.cfg_tick = (G.cfg_tick or 0) + 1
		if G.cfg_tick == 1 or G.cfg_tick % 2 == 1 then
			local F = rawget(_G, "HellBoxFrame")
			if G.cfg_tick == 1 or not (type(F) == "table" and type(F.io_claim) == "function") or F.io_claim() then
				pcall(read_cfg)
			else
				G.cfg_tick = G.cfg_tick - 1 -- 没拿到名额：下一次 tick 仍算「该读」
			end
		end
		pcall(install)

		-- 2026-11-25：HellBox 开没开着（hellbox_alive.lua）；2026-12-04（批次 0b）：房主房里有普通玩家时同样按原版暂停
		local alive = rawget(_G, "HellBoxAlive")

		G.alive_off = type(alive) == "table" and type(alive.off) == "function" and alive.off() or false

		local gate = rawget(_G, "HellBoxRoomGate")
		local blocked = false

		if type(gate) == "table" and type(gate.mixed) == "function" then
			local ok_m, yes = pcall(gate.mixed)

			blocked = ok_m and yes == true
		end

		G.blocked = blocked
		G.off = G.alive_off or G.blocked

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if not sm then
			return
		end

		local name = sm:get_current_state_name()
		local state = sm:get_current_state()

		if type(state) ~= "table" then
			return
		end

		if name ~= "game" then
			if G.mgr then
				stop_events()
			end

			if G.boss then
				boss_reset()
			end
		end

		-- 这一关结束了（当前 state 里的关卡不是定下设置的那个）：下一关再按最新设置定
		if G.frozen and G.frozen.gl ~= state.generated_level then
			G.frozen = nil
		end

		pcall(G.refresh_role, name, state)

		local st = trial_tick(name, state) or {}

		pcall(ammo_update)

		if name == "game" then
			surprise_update(state)
			pcall(saber_update, state)
			pcall(boots_update, state)

			local running = {}

			if G.mgr_event then
				running[#running + 1] = G.mgr_event
			end

			if G.drop_timer then
				running[#running + 1] = "drop"
			end

			if type(state.generated_level) == "table" and rawget(state.generated_level, "_hb_ghost") then
				running[#running + 1] = GHOST
			end

			if type(state.generated_level) == "table" and rawget(state.generated_level, "_hb_boss_invasion") and not G.off then
				running[#running + 1] = "boss_invasion"
			end

			for ev in pairs(SELF_EVENTS) do
				if self_on(ev) and not state.provinggrounds_seed then
					running[#running + 1] = ev
				end
			end

			table.sort(running)
			st.events = table.concat(running, ",")
		end

		st.role = G.role or "none"
		st.follow = G.cfg.follow ~= false and "1" or "0"
		st.host_state = G.host_state or ""
		st.host = G.host_raw or ""
		st.host_cmod_cards = G.host_cmod_cards or ""
		st.host_cmod_code = G.host_cmod_code or ""
		st.host_name = G.host_name or ""

		local hf = rawget(_G, "HellBoxFollow")

		st.host_follow = (G.role == "guest" and type(hf) == "table" and type(hf.host_raw) == "string") and hf.host_raw or ""

		local rkind = ""

		if type(gate) == "table" and type(gate.room_kind) == "function" then
			local ok_rk, rk = pcall(gate.room_kind)

			if ok_rk and type(rk) == "string" then
				rkind = rk
			end
		end

		st.room = rkind
		st.mixed = G.blocked and "1" or ""

		-- 2026-12-04（批次 0c）：房主这一局因为「有过普通玩家」整局锁着（普通玩家已经走了）；
		-- 客机：房主开着单独版分屏（CameraCTRL）时的模式（1 / 3），界面显示「跟着房主分屏」
		local mround = false

		if G.blocked and type(gate) == "table" and type(gate.mixed_round) == "function" then
			local ok_mr, yes_mr = pcall(gate.mixed_round)

			mround = ok_mr and yes_mr == true
		end

		st.mixed_round = mround and "1" or ""

		local hcam = 0

		if G.role == "guest" and type(gate) == "table" and type(gate.host_camera_mode) == "function" then
			local ok_hc, m = pcall(gate.host_camera_mode)

			hcam = ok_hc and tonumber(m) or 0
		end

		st.host_cam = hcam > 0 and tostring(hcam) or ""
		-- 批次 0d：这一局中途换我当房主、沿用原房主的配置（界面显示一条说明）
		st.inherit = (G.role == "host" and G.inherit_on) and "1" or ""

		write_status(st)
	end

	G.drop_update = drop_update  -- 离线测试用
	G.drop_ground = drop_ground
	G.spawn_custom_drop = spawn_custom_drop
	G.set_tod_lights_enabled = set_tod_lights_enabled
	G.request_boss_spawn = function(state, count)
		if type(G.boss) == "table" and type(state) == "table" and state.is_server == true and CMOD.boss_host_ok() then
			G.boss.pending = math.min(3, (G.boss.pending or 0) + math.max(1, tonumber(count) or 1))
			return true
		end
		return false
	end
	G.trigger_random_weapon = function(state, target_unit)
		if type(state) ~= "table" then return false end
		local pgc = rawget(_G, "ProvinggroundsConditions")
		local lsm = rawget(_G, "LuaSettingsManager")
		if type(pgc) ~= "table" or type(lsm) ~= "table" then return false end

		local upgrades = nil
		if rawget(_G, "SaveManager") and rawget(_G, "UserManager") then
			local ok_u, ups = pcall(function()
				return SaveManager:user_get("item_upgrades", UserManager:get_user_id(0))
			end)
			if ok_u and type(ups) == "table" then upgrades = ups end
		end

		local function swap_one(u)
			if not (u and Unit.alive(u) and EntityAux.owned(u) and EntityAux.has_component(u, "inventory")) then
				return false
			end
			local inv = EntityAux.state_master(u, "inventory")
			if type(inv) ~= "table" then return false end
			local cur_w = inv.current_weapon
			local slot = (cur_w and inv.sidearm_weapon == cur_w) and "sidearm_weapon" or "primary_weapon"
			local cur_path = (cur_w and Unit.alive(cur_w)) and Unit.get_data(cur_w, "settings_path") or nil
			local picked, upg
			if slot == "sidearm_weapon" then
				picked, upg = pgc.get_random_upgraded_sidearm_weapon(upgrades, cur_path)
			else
				picked, upg = pgc.get_random_upgraded_primary_weapon_by_filter(CMOD.WEAPON_FILTER, upgrades, cur_path)
			end
			if type(picked) ~= "table" or not picked.unit_path then return false end
			local mod = lsm:get_modified_settings(picked.unit_path, upg)
			if type(mod) ~= "table" or type(mod.weapon_info) ~= "table" then return false end
			EntityAux.queue_command_master(u, "inventory", "set_weapon", {
				weapon_slot = slot,
				infinite_mags = false,
				ignore_set_ammo = false,
				num_mags = 1,
				weapon_path = picked.unit_path,
				num_rounds = mod.weapon_info.magazine_capacity,
				upgrade_value = upg
			})
			return true
		end

		local any = false
		if target_unit ~= nil then
			local ok, did = pcall(swap_one, target_unit)
			return ok and did == true
		end
		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			pcall(function()
				if go and go:exists() and go:owned() then
					local u = go:get("avatar_unit")
					if swap_one(u) then any = true end
				end
			end)
		end
		return any
	end
	G.real_ghost_ok = function(gl)
		if type(gl) ~= "table" then return false end
		local env = type(gl.environment) == "table" and gl.environment.path
		local se_name = type(env) == "string" and type(gl.shading_environment) == "string" and (env .. gl.shading_environment)
		local ok, real = pcall(real_ghost_ok, gl, se_name)
		return ok and real == true
	end
	G.cmod_hash = CMOD.hash
	G.cmod_match = function(code)
		local gate = rawget(_G, "HellBoxRoomGate")

		if type(gate) == "table" and type(gate.plain_guest) == "function" then
			local ok_p, yes = pcall(gate.plain_guest)

			if ok_p and yes == true then
				return false
			end
		end

		if G.role ~= "guest" or G.off or G.cfg.follow == false then return false end
		if type(G.host_cmod_hash) ~= "string" or G.host_cmod_hash == "" then return false end
		if type(code) ~= "string" or code == "" then return false end
		return CMOD.hash(code) == G.host_cmod_hash
	end
	G.with_fake = with_fake
	G.self_on = self_on
	G.ghost_on = ghost_on
	G.will_ghost = will_ghost
	G.parse_play = parse_play
	G.play_string = play_string
	G.boss_pkg = boss_invasion_pkg
	G.boss_update = boss_update
	G.boss_record_kill = boss_record_kill
	G.boss_reset = boss_reset
	G.wrap_boss_level = wrap_boss_level
	G.wrap_boss_kills = wrap_boss_kills
	G.wrap_boss_map = wrap_boss_map
	G.wrap_boss_objective_list = CMOD.wrap_boss_objective_list
	G.boss_hud_state = CMOD.boss_hud_state
	G.boss_hud_encode = CMOD.boss_hud_encode
	G.boss_draw_objective_row = CMOD.boss_draw_objective_row

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.tick then
		local orig = wm.update
		local next_check = 0

		G.tick = function(self, ...)
			local now = Application.time_since_launch()

			if now >= next_check then
				next_check = now + 0.5

				local ok, err = pcall(tick)

				if not ok then
					G.tick_errors = (G.tick_errors or 0) + 1

					if G.tick_errors < 5 then
						log(err)
					end
				end
			end

			return orig(self, ...)
		end
		wm.update = G.tick
	end
end
