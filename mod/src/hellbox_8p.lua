-- [hellbox 8p] 8 人房间（HD1-039，2026-11-26 用户定）。由 build.py 追加到 character_state_machine 末尾。
-- 只有「多人」页开关打开时才生效（编译时填 "@HELLBOX_8P@"）；那时 eight_players.py 也把原版脚本里玩家数的 4 改成了 8。
--
-- 规则（用户定）：
-- ① 房间里有原版玩家（没开 8 人模式的）就按 4 人房：总人数到 4 就满；全是开了 8 人模式的才能进到 8 人。
--    原版游戏只有 4 个位置，房间里一出现第 5 号玩家，原版玩家的游戏就会闪退；所以原版玩家进门还要求 5～8 号位置都空着。
--    如果「多人」页开了「只让 HellBox 玩家进」（@HELLBOX_8P_ONLY@），不带 |hb8 的玩家一律拦下；飞船出发舱 2 号座位有人时也拦下原版玩家。
--    怎么认：开了 8 人模式的玩家申请加入时，在 engine_hash（原版房主只写日志、不检查）后面带暗号 |hb8。
--    房主收到申请（rpc_on_join_request）、本地手柄加入（rpc_add_local_player_request，房主自己的手柄也走这个）时按上面规则拦，
--    拦下的照原版回「房间已满」。认不出的玩家一律当原版。
-- ② 救援一次最多复活 4 个人（用户：人多了相当于加一点难度）：救援消息 rpc_on_respawn 的名单只有 4 格，
--    先救死得早的，多出来的人等下一次救援（下一次会重新收集死人）。
-- ③ 出发舱（2026-11-29 用户定）：飞船里 4 个舱，全是开了 8 人模式的房间里每舱最多进 2 人（4 × 2 = 8），
--    所有人都进去后触发原版倒计时 3 秒出发；房里有原版玩家时回到每舱 1 人（防止原版电脑读 2 号座位报错）。
-- ③ 第 5～8 人：补 4 种颜色和 4 个默认名字；面板两种摆法（「多人」页选）：两排（5～8 号在 1～4 号正上方，1～4 号开地图时上面那排让到地图上方）/ 小一号一排（按在场人数居中）；另有「省略显示」开关（平时只留名字条，按呼叫支援/开地图照常展开）；本机玩家那一栏名字更亮。
-- ④ 装备界面只有 4 栏：有人在 5～8 号时，每台电脑先画自己的栏（本机 2P 也算），再按顺序补满 4 栏。
--    原版装备界面只给画出来的栏同步选择，不这么排的话第 5～8 号玩家选的装备发不出去。
-- 这些规则和 HellBox 开没开着无关（不看 hellbox_alive）：原版脚本已经改成 8 人，规则不在就会闪退。
do
	local G = HellBox8P or {}

	HellBox8P = G
	G.on = "@HELLBOX_8P@" == "1"

	if G.on then
		local SIG = "|hb8"
		local HB_ONLY = "@HELLBOX_8P_ONLY@" == "1" -- 【用户 2026-11-29】「只让 HellBox 玩家进」开关，编译时由 build.py 替换
		local OLD_MAX = 4 -- 原版游戏的位置数
		local ROW_GAP = 16 -- 【暂定】两排面板之间的空隙（设计尺寸 1280×720 下的像素），等实机截图再调
		local pod_extra_busy -- 前置声明，实现在下方「出发舱」段

		-- 【用户 2026-11-26 认可】第 5～8 人：红、白、青、粉（饱和度照原版 4 色压低）
		local COLORS = {
			{ 255, 196, 72, 60 },
			{ 255, 214, 214, 214 },
			{ 255, 64, 172, 190 },
			{ 255, 212, 112, 156 }
		}
		local NAMES = { "E. Eriksson", "F. Moreau", "G. Tanaka", "H. Novak" }

		G.peers = G.peers or {} -- 房主记：peer_id -> true（开了 8 人模式）/ false（原版）
		-- 房间数据 hb8p 里出现过的 peer_id 末 6 位（2026-11-28：刚进房时 Steam 成员表没同步全，只按成员表记会漏人，
		-- 房主一掉、接手的人不认得房里的人，房间又按 4 人挡）。先记末 6 位，用到时再对人。
		G.tails = G.tails or {}

		local PEER_TAIL = 6

		local function peer_tail(p)
			return type(p) == "string" and p:sub(-PEER_TAIL) or nil
		end

		-- 这个人开了 8 人模式吗：他自己申请加入时说的为准（true / false），没说过就看名单里有没有他
		local function known_8p(p)
			local v = G.peers[p]

			if v ~= nil then
				return v == true
			end

			local tl = peer_tail(p)

			return tl ~= nil and G.tails[tl] == true
		end

		local function log(msg)
			if rawget(_G, "HellBoxLog") then
				HellBoxLog("hellbox_8p", msg)
			end
		end

		-- 装备界面画哪几栏（menu_screen_loadout 的 update 里原版写死的 {1, 2, 3, 4} 改成了读这个全局变量）
		if type(rawget(_G, "favorite_loadout_index")) ~= "table" then
			rawset(_G, "favorite_loadout_index", { 1, 2, 3, 4 })
		end

		local function mark_engine_hash()
			local eh = rawget(_G, "BUILD_ENGINE_HASH")

			if type(eh) == "string" and not eh:find(SIG, 1, true) then
				rawset(_G, "BUILD_ENGINE_HASH", eh .. SIG)
			end
		end

		local function my_peer()
			local net = rawget(_G, "Network")
			local ok, p = pcall(net.peer_id)

			return ok and p or nil
		end

		local function is_host()
			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby

			if type(lobby) ~= "table" then
				return false
			end

			local ok, host = pcall(lobby.is_host, lobby)

			return ok and host
		end

		-- 数房间里的位置。skip_peer：这个人自己预留的空位不算（他正要把本地玩家放进去）
		-- 返回：占了几个位置、5～8 号有没有人、有没有原版玩家
		local function scan(self, skip_peer)
			local me = my_peer()
			local used, high, old = 0, false, false

			for i, pl in ipairs(self.players or {}) do
				local go = pl.player_go
				local exists = go ~= nil and go:exists()
				local res = pl.reserved_info
				local peer = exists and go:owner() or (res and res.peer_id) or nil
				local busy = exists or res ~= nil or pl.occupied_time ~= nil

				if busy and not exists and res and skip_peer ~= nil and res.peer_id == skip_peer then
					busy = false
				end

				if busy then
					used = used + 1

					if i > OLD_MAX then
						high = true
					end
				end

				if peer ~= nil and peer ~= me and not known_8p(peer) then
					old = true
				end
			end

			return used, high, old
		end

		local function wrap_join(cls, tag)
			if type(cls) ~= "table" or rawget(cls, "_hb8_join") or type(cls.rpc_on_join_request) ~= "function" then
				return
			end

			local orig = cls.rpc_on_join_request

			cls.rpc_on_join_request = function(self, peer, game_hash, engine_hash, np_id, num_local, ...)
				if is_host() then
					local modded = type(engine_hash) == "string" and engine_hash:find(SIG, 1, true) ~= nil
					local ok, deny_reason = pcall(function()
						G.peers[peer] = modded

						local used, high, old = scan(self)
						local n = used + (tonumber(num_local) or 1)

						if not modded then
							if HB_ONLY then
								return "hb_only"
							end

							if pod_extra_busy and pod_extra_busy() then
								return "pod_busy"
							end

							if high or n > OLD_MAX then
								return "full"
							end

							return nil
						end

						if old and n > OLD_MAX then
							return "full"
						end

						return nil
					end)

					if not ok then
						log(tag .. " join check error, deny: " .. tostring(deny_reason))
					end

					if not ok or deny_reason then
						log(string.format("%s deny %s (8p=%s, reason=%s)", tag, tostring(peer), tostring(modded), ok and deny_reason or "error"))
						pcall(self.network_router.transmit_to, self.network_router, peer, "rpc_on_join_denied", "network_join_denied_game_full")

						return
					end
				end

				return orig(self, peer, game_hash, engine_hash, np_id, num_local, ...)
			end
			cls._hb8_join = true
		end

		local function wrap_add_local(cls, tag)
			if type(cls) ~= "table" or rawget(cls, "_hb8_add") or type(cls.rpc_add_local_player_request) ~= "function" then
				return
			end

			local orig = cls.rpc_add_local_player_request

			cls.rpc_add_local_player_request = function(self, peer, pad, index, ...)
				if is_host() then
					local ok, block = pcall(function()
						local used, _high, old = scan(self, peer)

						if peer ~= my_peer() and not known_8p(peer) then
							old = true
						end

						return old and used >= OLD_MAX
					end)

					if not ok then
						log(tag .. " add check error, deny: " .. tostring(block))
					end

					if not ok or block then
						return -- 原版没有空位时也是什么都不回
					end
				end

				return orig(self, peer, pad, index, ...)
			end
			cls._hb8_add = true
		end

		-- 救援名单最多 4 个（消息格子只有 4 个），先救死得早的。
		-- 原版名单按座位号 1→8 排（房主坐 1 号，总排第一），原版人人都救所以无所谓；截成 4 个就得按死的先后排
		-- （用户 2026-11-26：「复活不是按照先死的顺序先复活……每次我作为房主都是优先复活的」）。
		G.died = G.died or {} -- 玩家 index → 第几个死的（越小越早）
		G.death_seq = G.death_seq or 0

		local function record_death(self, unit)
			for _, p in ipairs(self.players or {}) do
				local go = p.player_go

				if go and go:exists() and go:has("avatar_unit") and go:get("avatar_unit") == unit then
					G.death_seq = G.death_seq + 1
					G.died[go:get("index")] = G.death_seq

					return
				end
			end
		end

		-- 死人名单 → 最早死的 4 个；没记到死亡的（比如掉线重进）排最后，同样按座位号
		local function earliest_dead(list)
			local order = {}

			for k, idx in ipairs(list) do
				order[k] = { idx = idx, t = G.died[idx] or math.huge, k = k }
			end

			table.sort(order, function(x, y)
				if x.t ~= y.t then
					return x.t < y.t
				end

				return x.k < y.k
			end)

			local out = {}

			for k = 1, OLD_MAX do
				out[k] = order[k].idx
			end

			return out
		end

		local function wrap_respawn(sg)
			if type(sg) ~= "table" or rawget(sg, "_hb8_respawn") or type(sg.on_stratagem_pre_activated) ~= "function" then
				return
			end

			if type(sg.on_player_death) == "function" then
				local orig_death = sg.on_player_death

				sg.on_player_death = function(self, unit, ...)
					local ok, err = pcall(record_death, self, unit)

					if not ok then
						log("record death failed: " .. tostring(err))
					end

					return orig_death(self, unit, ...)
				end
			end

			local orig = sg.on_stratagem_pre_activated

			sg.on_stratagem_pre_activated = function(self, strat, ...)
				local r = self.network_router

				if type(strat) ~= "table" or strat.name ~= "stratagem_reinforce" or type(r) ~= "table" then
					return orig(self, strat, ...)
				end

				local own = rawget(r, "transmit_to_all")
				local send = r.transmit_to_all

				r.transmit_to_all = function(rr, name, a, b, c, list, ...)
					if name == "rpc_on_respawn" and type(list) == "table" then
						if #list > OLD_MAX then
							local ok, out = pcall(earliest_dead, list)

							if not ok then
								log("sort dead failed: " .. tostring(out))
								out = { list[1], list[2], list[3], list[4] }
							end

							log("reinforce: " .. #list .. " dead, sending " .. table.concat(out, ","))
							list = out
						end

						for _, idx in ipairs(list) do
							G.died[idx] = nil -- 救起来了，下次死重新记
						end
					end

					return send(rr, name, a, b, c, list, ...)
				end

				local res = { pcall(orig, self, strat, ...) }

				rawset(r, "transmit_to_all", own)

				if not res[1] then
					error(res[2], 0)
				end

				return unpack(res, 2)
			end
			sg._hb8_respawn = true
		end

		-- 出发舱（2026-11-29 用户定）：飞船里有 4 个出发舱，开了 8 人房间就每舱最多坐 2 人（4 × 2 = 8）；
		-- 8 个人全进后自然触发原版「所有人都进去了 → 倒计时压到 3 秒」（lua__states__state_menu.lua:1723-1725）。
		-- 没装 mod 的电脑只有 1 号座位的设置（unknown_891d973a13126b76.lua），看到有人坐 2 号座位会报错，
		-- 所以房里有原版玩家时回到每舱 1 人（并把 2～4 号座位的人请出去），有人坐 2 号座位时也拒原版玩家进房。
		local POD_UNIT = "gameobjects/gameobject_hellpod_menu" -- 【源码】lua__generated__unit_path_to_network_object.lua:1074
		local POD_CAP = 2 -- 【用户 2026-11-29】每舱最多坐 2 人
		local POD_STALE = 1 -- 【暂定】秒，规则过期时间（不在飞船 / 未更新则回原版每舱 1 人）
		local POD_KICK_GAP = 1 -- 【暂定】秒，有原版玩家时请出 2～4 号座位玩家的重发间隔
		local POD_EMPTY = {} -- draw_ui 临时替换 seated_units 用的空表

		G.pod = G.pod or { cap = 1, close_all = false, extra_busy = false, t = -math.huge, kick_t = -math.huge }

		-- 设置表可能套了一层保护（loadout_settings.lua:4420 / strat_params.lua:90-104），写的时候写里面那份
		local function inner(t)
			if type(t) ~= "table" then
				return t
			end

			if getmetatable(t) == nil then -- 没有元表的普通表（载具等每帧都会问到）：直接取，不建闭包、不 pcall
				local p = rawget(t, "__protected_table")

				return type(p) == "table" and p or t
			end

			local ok, p = pcall(function()
				return t.__protected_table
			end)

			if ok and type(p) == "table" then
				return p
			end

			return t
		end

		-- 识别出发舱的 seat_info 并幂等补齐第 2 个座位（浅拷贝 1 号座位的全部字段，含 can_interact 函数）
		local function pod_seats(list)
			list = inner(list)

			if type(list) ~= "table" then
				return nil
			end

			local first = inner(list[1])

			if type(first) ~= "table" or first.name ~= "drop_pod" or first.attach_node ~= "j_character_attach" then
				return nil
			end

			if #list == 1 then
				local copy = {}

				for k, v in pairs(first) do
					copy[k] = v
				end

				list[2] = copy
			end

			return list
		end

		-- 从上下文或设置管理器取某个单位的出发舱座位表（setup_slave 先调 reload_slave 再赋 state.seat_info，不能只看 state.seat_info）。
		-- state.seat_info 已经有了就只看它（不是舱就是 nil），没有时才去查设置表，免得载具等每次交互都多查两遍设置
		local function unit_pod_seats(unit, ctx)
			local st = type(ctx) == "table" and ctx.state

			if type(st) == "table" and st.seat_info ~= nil then
				return pod_seats(st.seat_info)
			end

			local seats

			local cfg = type(ctx) == "table" and inner(ctx.settings)

			if type(cfg) == "table" then
				seats = pod_seats(cfg.seat_info)

				if seats then
					return seats
				end
			end

			local lsm = rawget(_G, "LuaSettingsManager")

			if unit ~= nil and type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
				local ok, s = pcall(lsm.get_settings_by_unit, lsm, unit)

				if ok and type(s) == "table" then
					seats = pod_seats(inner(s).seat_info)

					if seats then
						return seats
					end
				end
			end

			local ls = rawget(_G, "LoadoutSettings")

			if unit ~= nil and type(ls) == "table" and type(ls.get_upgraded_settings) == "function" then
				local ok, s = pcall(ls.get_upgraded_settings, unit)

				if ok and type(s) == "table" then
					seats = pod_seats(inner(s).seat_info)

					if seats then
						return seats
					end
				end
			end

			return nil
		end

		local function ensure_pod_settings()
			local lsm = rawget(_G, "LuaSettingsManager")

			if type(lsm) ~= "table" or type(lsm.get_settings_by_unit_path) ~= "function" then
				return
			end

			local ok, cfg = pcall(lsm.get_settings_by_unit_path, lsm, POD_UNIT)

			if ok and type(cfg) == "table" then
				local raw = inner(cfg)

				if type(raw) == "table" then
					pod_seats(raw.seat_info)
				end
			end
		end

		local function pod_fresh()
			return (Application.time_since_launch() - G.pod.t) < POD_STALE
		end

		local function pod_cap()
			if G.pod.cap == POD_CAP and pod_fresh() then
				return POD_CAP
			end

			return 1
		end

		pod_extra_busy = function()
			return G.pod.extra_busy and pod_fresh()
		end

		local function pod_free_seat(st, seats)
			seats = seats or (type(st) == "table" and pod_seats(st.seat_info))

			if not seats or type(st) ~= "table" or type(st.seated_units) ~= "table" then
				return nil
			end

			local n = math.min(pod_cap(), #seats)

			for k = 1, n do
				if st.seated_units[k] == nil then
					return k
				end
			end

			return nil
		end

		-- 临时把 actor_to_seat 里指向 1..n_seats 的项改成 seat_idx，跑完原版（无论成败）先还原再抛错
		local function with_pod_actor_seat(st, n_seats, seat_idx, fn, ...)
			local map = type(st) == "table" and st.actor_to_seat

			if type(map) ~= "table" then
				return fn(...)
			end

			local saved = {}

			for k, v in pairs(map) do
				if type(v) == "number" and v >= 1 and v <= n_seats then
					saved[k] = v
					map[k] = seat_idx
				end
			end

			local res = { pcall(fn, ...) }

			for k, v in pairs(saved) do
				map[k] = v
			end

			if not res[1] then
				error(res[2], 0)
			end

			return unpack(res, 2)
		end

		local function update_pod_rules(self)
			local _u, _h, old = scan(self)

			G.pod.cap = old and 1 or POD_CAP

			local active = 0

			for _, pl in ipairs(self.players or {}) do
				local go = pl.player_go

				if go ~= nil and go:exists() then
					active = active + 1
				end
			end

			local occupied = 0

			if type(self.get_occupied_drop_pod_count) == "function" then
				local ok, n = pcall(self.get_occupied_drop_pod_count, self)

				if ok and type(n) == "number" then
					occupied = n
				end
			end

			local ms = self.menu_state
			local late = ms ~= nil and (ms == self.MENU_STATE_BRIEFING or ms == self.MENU_STATE_LOADOUT or ms == self.MENU_STATE_START_MISSION)

			G.pod.close_all = late or (active > 0 and occupied >= active)

			local now = Application.time_since_launch()
			local extra_busy = false
			local em = self.entity_manager

			if type(em) == "table" and type(em.get_master_entities) == "function" then
				local ok, pods = pcall(em.get_master_entities, em, "drop_pod")

				if ok and type(pods) == "table" then
					local kicked = 0
					local can_kick = G.pod.cap == 1 and (now - G.pod.kick_t >= POD_KICK_GAP)

					for pod_unit in pairs(pods) do
						if EntityAux.has_component_master(pod_unit, "seat") then
							local seat = EntityAux.state_master(pod_unit, "seat")
							local su = type(seat) == "table" and seat.seated_units

							if type(su) == "table" then
								for k = 2, OLD_MAX do
									local u = su[k]

									if u ~= nil and Unit.alive(u) then
										extra_busy = true

										if can_kick and self.network_router then
											local owner = EntityAux.owner(pod_unit)

											if owner ~= nil then
												pcall(self.network_router.transmit_to, self.network_router, owner, "rpc_on_want_to_exit_seat", pod_unit, u, false)
												kicked = kicked + 1
											end
										end
									end
								end
							end
						end
					end

					if kicked > 0 then
						G.pod.kick_t = now
						log("pod cap=1: asked " .. kicked .. " player(s) in extra pod seats to exit")
					end
				end
			end

			G.pod.extra_busy = extra_busy
			G.pod.t = now
		end

		local function wrap_pod_menu(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_pod") or type(cls.update) ~= "function" then
				return
			end

			local orig = cls.update

			cls.update = function(self, ...)
				local res = { orig(self, ...) }
				local ok, err = pcall(update_pod_rules, self)

				if not ok and not G.pod_err then
					G.pod_err = true
					log("pod rules failed: " .. tostring(err))
				end

				return unpack(res)
			end
			cls._hb8_pod = true
		end

		-- 舱什么时候关：照原版 lua__components__drop_pod_component.lua:26-65，只在 2 人规则生效时把「有人就关」改成
		-- 「满员（n >= cap）或全员进舱 / 进入简报后（G.pod.close_all）才关」，空舱保持开着
		local function wrap_drop_pod(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_pod") or type(cls.update_masters) ~= "function" then
				return
			end

			local orig = cls.update_masters

			cls.update_masters = function(self, entities, dt, ...)
				if pod_cap() ~= POD_CAP then
					return orig(self, entities, dt, ...)
				end

				for unit, ctx in pairs(entities) do
					local state = ctx.state
					local info = ctx.settings.drop_pod_info

					if not state.is_dropped and not state.is_disabled then
						local seat = EntityAux.state_master(unit, "seat")
						local seats = type(seat) == "table" and pod_seats(seat.seat_info)
						local cap = seats and math.min(POD_CAP, #seats) or 1
						local n = 0

						for k = 1, OLD_MAX do
							if seat.seated_units[k] ~= nil and Unit.alive(seat.seated_units[k]) then
								n = n + 1
							end
						end

						local want_open = n == 0 or (n < cap and not G.pod.close_all)

						if want_open ~= state.do_open then
							state.do_open = want_open

							if state.do_open then
								state.delay = info.open_delay
							else
								state.delay = info.close_delay
							end
						end

						if state.do_open ~= state.is_open then
							state.delay = state.delay - dt

							if state.delay < 0 then
								state.is_open = state.do_open
								state.dirty = true
							end
						end
					end

					self:queue_command_master(unit, "seat", "set_enabled", state.is_open and not state.is_disabled)
				end
			end
			cls._hb8_pod = true
		end

		-- 座位组件：房主端交互挑空座、客机端 can_interact 按空座判断、draw_ui 只画一次「进入」提示
		local function wrap_seat(cls)
			if type(cls) ~= "table" then
				return
			end

			if type(cls.command_master) == "function" and not rawget(cls, "_hb8_pod_cmd") then
				local orig_cmd = cls.command_master

				cls.command_master = function(self, unit, context, msg, data, ...)
					if msg == "interact" then
						local st = type(context) == "table" and context.state
						local seats = type(st) == "table" and unit_pod_seats(unit, context)

						if seats then
							local j = pod_free_seat(st, seats) or 1

							return with_pod_actor_seat(st, #seats, j, orig_cmd, self, unit, context, msg, data, ...)
						end
					end

					return orig_cmd(self, unit, context, msg, data, ...)
				end
				cls._hb8_pod_cmd = true
			end

			if type(cls.reload_slave) == "function" and not rawget(cls, "_hb8_pod_reload") then
				local orig_reload = cls.reload_slave

				cls.reload_slave = function(self, unit, context, ...)
					local seats = unit_pod_seats(unit, context)
					local res = { orig_reload(self, unit, context, ...) }
					local st = type(context) == "table" and context.state

					seats = unit_pod_seats(unit, context) or seats

					if seats and type(st) == "table" and type(st.can_interact) == "function" and st._hb8_ci ~= st.can_interact then
						local orig_ci = st.can_interact
						local wrapped = function(interactor, actor, ...)
							local cur_seats = pod_seats(st.seat_info) or seats
							local j = pod_free_seat(st, cur_seats)

							if not j then
								return false
							end

							return with_pod_actor_seat(st, #cur_seats, j, orig_ci, interactor, actor, ...)
						end

						st.can_interact = wrapped
						st._hb8_ci = wrapped
					end

					return unpack(res)
				end
				cls._hb8_pod_reload = true
			end

			if type(cls.draw_ui) == "function" and not rawget(cls, "_hb8_pod_draw") then
				local orig_draw = cls.draw_ui

				cls.draw_ui = function(self, data, ...)
					local ctx = type(data) == "table" and data[2]
					local st = type(ctx) == "table" and ctx.state
					local seats = type(st) == "table" and pod_seats(st.seat_info)

					if not seats or #seats < 2 then
						return orig_draw(self, data, ...)
					end

					local j = pod_free_seat(st, seats)

					if not j then
						return
					end

					local old_info, old_units = st.seat_info, st.seated_units

					st.seat_info = { seats[j] }
					st.seated_units = POD_EMPTY

					local res = { pcall(orig_draw, self, data, ...) }

					st.seat_info, st.seated_units = old_info, old_units

					if not res[1] then
						error(res[2], 0)
					end

					return unpack(res, 2)
				end
				cls._hb8_pod_draw = true
			end
		end

		-- 状态栏（面板）：HellBox「多人」页选（用户 2026-11-26 / 2026-11-29 要的），编译时填 "@HELLBOX_8P_HUD@"，如 "small" / "rows+compact" / "small+compact"
		--   摆法二选一（老设置里的 "sides" 自然落回 "rows"）：
		--     rows  = 两排（默认）：1～4 号照原版，5～8 号在原来那排正上方第二排；1～4 号开地图时第二排一步让到地图上方
		--     small = 小一号一排：按在场人数缩小排成一排并在屏幕下方居中，不留空位
		--   compact = 省略显示（开关，两种摆法都能配）：借原版 always_minimized，平时只留 35 高的名字条，按呼叫支援/开地图照常展开
		--   本机玩家高亮（常开）：本机玩家（player_go:owned()）的名字字改成纯白、名字条底色调亮，一眼认出自己
		-- 缩小是借原版的界面缩放：HdGui 画东西时位置、大小、字号都乘 ui_scale，画某一栏时临时把它乘上 SMALL。
		local HUD_CFG = "@HELLBOX_8P_HUD@"
		local HUD_MODE = HUD_CFG:find("small", 1, true) and "small" or "rows"
		local COMPACT = HUD_CFG:find("compact", 1, true) ~= nil -- 【用户 2026-11-29】省略显示开关
		local MAX = 8
		local SMALL = 0.58 -- 【暂定】8 × 248 × 0.58 + 7 × 10 ≈ 1221，正好放进 1280 宽，等实机截图再调
		local SMALL_GAP = 10 -- 【暂定】小一号一排横向间距（设计像素）
		local DESIGN_W = 1280 -- 【源码】lua__gui__hd_gui.lua:16-19（design_resolution.width）
		local PANEL_DEFAULT_W = 248 -- 【源码】lua__settings__hud_settings_default.lua:17（players.default.width）
		local POS_EPS = 0.01 -- 【用户 2026-11-29】换位判定阈值（设计像素），差超过此值就清缓存并重建保留型对象
		local MAP_SETTLE_EPS = 1 -- 【用户 2026-11-29】关闭地图后等面板缩到离目标高度 < 1 像素再让第二排落回
		local VANILLA_NAME_A = 255 -- 【源码】lua__hud__hud.lua:2011（draw_rank_and_title 写死的浅灰名字色 alpha）
		local VANILLA_NAME_RGB = 178 -- 【源码】lua__hud__hud.lua:2011（draw_rank_and_title 写死的浅灰名字色 R/G/B）
		local SELF_NAME_COLOR = { 255, 255, 255, 255 } -- 【暂定】【用户 2026-11-29】本机玩家名字字色（纯白），等实机截图再调
		local SELF_NAME_BAR_COLOR = { 200, 80, 80, 80 } -- 【暂定】【用户 2026-11-29】本机玩家名字条底色（原版 lua__settings__hud_settings_default.lua:158 为 180,35,35,35），等实机截图再调

		local scaled = false -- 正在缩小画：这时 get_player_hud_pos 给缩放后的坐标（hd_gui:move 会再乘回去）
		local self_bar_box -- 本机玩家名字条底色的 boxed Quaternion（按需构造一次）
		local orig_color_fn -- 临时替换全局 Color 时保存真正的 Color，供代理表转发
		local self_color_proxy = setmetatable({}, {
			__call = function(_, a, r, g, b, ...)
				if a == VANILLA_NAME_A and r == VANILLA_NAME_RGB and g == VANILLA_NAME_RGB and b == VANILLA_NAME_RGB then
					return orig_color_fn(SELF_NAME_COLOR[1], SELF_NAME_COLOR[2], SELF_NAME_COLOR[3], SELF_NAME_COLOR[4])
				end

				return orig_color_fn(a, r, g, b, ...)
			end,
			__index = function(_, k)
				return orig_color_fn[k]
			end
		})

		local function hud_scale(i)
			return HUD_MODE == "small" and SMALL or 1
		end

		local function panel_width(self, j)
			local info = self.hud_info and self.hud_info[j]

			return info and info.width or PANEL_DEFAULT_W
		end

		-- 同一帧预判本栏状态（优先级照原版 lua__hud__hud.lua:1301-1307），用于 compact 决定 always_minimized：
		-- 必须在调原版 draw_hud 之前判断，否则进入 map 当帧会走 minimized 分支却把 last_state 记成 "map"（1378-1379 行），
		-- 下一帧跳过 init_map（1361-1365 行）导致地图异常。
		local function predict_hud_state(self, info, unit)
			if info.respawn_countdown then
				return "countdown"
			end

			if self.state_name == "menu" or self.minimize_huds then
				return "dead"
			end

			local cc = rawget(_G, "CharacterComponent")

			if type(cc) == "table" and type(cc.get_hud_state) == "function" then
				local ok, st = pcall(cc.get_hud_state, unit)

				if ok and st ~= nil then
					return st
				end
			end

			return "normal"
		end

		-- 小一号一排：按在场槽位（player_go:exists()）排前、空槽位排后，保证在场玩家连续且居中
		local function update_small_order(self, players)
			local order, empty, seen = {}, {}, {}

			if type(players) == "table" then
				for j, pl in ipairs(players) do
					local go = type(pl) == "table" and pl.player_go

					if go and go:exists() then
						order[#order + 1] = j
					else
						empty[#empty + 1] = j
					end

					seen[j] = true
				end
			end

			local active = #order

			for _, j in ipairs(empty) do
				order[#order + 1] = j
			end

			for j = 1, MAX do
				if not seen[j] then
					order[#order + 1] = j
				end
			end

			local idx_of = {}

			for k, slot in ipairs(order) do
				idx_of[slot] = k
			end

			self._hb8_order = order
			self._hb8_idx = idx_of
			self._hb8_active_n = active
		end

		-- 两排模式：第一排（1～4 号）在场且展开地图（含正在收起）的栏里最大的目标高度；没有返回 0（同帧幂等）
		local function row2_lift(self)
			local h = 0
			local infos = self.hud_info

			if type(infos) ~= "table" then
				return 0
			end

			for j = 1, OLD_MAX do
				local info = infos[j]

				if type(info) == "table" and info.was_active and type(info._hb8_map_h) == "number" and info._hb8_map_h > h then
					h = info._hb8_map_h
				end
			end

			return h
		end

		-- 第 i 栏左下角在设计尺寸（1280×720）里的位置
		local function design_pos(self, orig, i)
			local s = HudSettings.settings.player_hud
			local m = Vector3Aux.unbox(self.state_name == "menu" and s.margin_menu or s.margin)

			if HUD_MODE == "small" then
				local order = self._hb8_order
				local n = order and math.max(1, self._hb8_active_n or 0) or MAX
				local pos_idx = self._hb8_idx and self._hb8_idx[i] or i
				local total = -SMALL_GAP

				for k = 1, n do
					local slot = order and order[k] or k

					total = total + panel_width(self, slot) * SMALL + SMALL_GAP
				end

				local x = (DESIGN_W - total) / 2

				for k = 1, pos_idx - 1 do
					local slot = order and order[k] or k

					x = x + panel_width(self, slot) * SMALL + SMALL_GAP
				end

				return Vector3(x, m.y, 0)
			end

			if i <= OLD_MAX then
				return orig(self, i)
			end

			local x = 0

			for j = OLD_MAX + 1, i - 1 do
				x = x + panel_width(self, j) + s.spacing
			end

			local hh = s.hud_heights
			local rest_h = (COMPACT or self.state_name == "menu" or self.minimize_huds) and hh.minimized or hh.normal
			local lift_h = row2_lift(self)
			local base_h = lift_h > rest_h and lift_h or rest_h

			return Vector3(m.x + x, m.y + base_h + hh.name_bar + hh.color_bar + ROW_GAP, 0)
		end

		-- 用缩小的比例跑 fn（k = 1 时直接跑）；hd_gui 和这一栏的地图 gui 一起缩，跑完（出错也）还原
		local function with_scale(self, k, map_gui, fn, ...)
			if k == 1 or type(self.hd_gui) ~= "table" then
				return fn(...)
			end

			local guis = { self.hd_gui, type(map_gui) == "table" and map_gui or nil }
			local olds = {}

			for n, g in ipairs(guis) do
				olds[n] = g.ui_scale
				g.ui_scale = g.ui_scale * k
			end

			scaled = true

			local res = { pcall(fn, ...) }

			scaled = false

			for n, g in ipairs(guis) do
				g.ui_scale = olds[n]
			end

			if not res[1] then
				error(res[2], 0)
			end

			return unpack(res, 2)
		end

		local function is_local_player(player)
			local go = type(player) == "table" and player.player_go

			if not go or type(go.owned) ~= "function" then
				return false
			end

			local ok, own = pcall(go.owned, go)

			return ok and own == true
		end

		local function wrap_hud(h)
			if type(h) ~= "table" or rawget(h, "_hb8_pos") or type(h.get_player_hud_pos) ~= "function" then
				return
			end

			local orig = h.get_player_hud_pos

			h.get_player_hud_pos = function(self, i, ...)
				if type(i) ~= "number" or (HUD_MODE == "rows" and i <= OLD_MAX) then
					return orig(self, i, ...)
				end

				local pos = design_pos(self, orig, i)

				if scaled then
					local k = hud_scale(i)

					pos = Vector3(pos.x / k, pos.y / k, 0)
				end

				return pos
			end
			h._hb8_pos = true

			-- 小一号一排：每帧画之前先按在场名单排好序号
			if HUD_MODE == "small" and type(h.update) == "function" then
				local orig_update = h.update

				h.update = function(self, dt, players, ...)
					local ok, err = pcall(update_small_order, self, players)

					if not ok and not G.order_err then
						G.order_err = true
						log("small order error: " .. tostring(err))
					end

					return orig_update(self, dt, players, ...)
				end
			end

			-- 面板本体：省略显示、位置变动清缓存重建、缩小画、记录第一排地图展开高度
			if type(h.draw_hud) == "function" then
				local orig_draw = h.draw_hud

				h.draw_hud = function(self, dt, unit, vp, i, pos, health, inv, char, p, ...)
					local info = type(i) == "number" and self.hud_info and self.hud_info[i]

					if not info then
						return orig_draw(self, dt, unit, vp, i, pos, health, inv, char, p, ...)
					end

					if COMPACT then
						local st = predict_hud_state(self, info, unit)

						info.always_minimized = st ~= "map" and st ~= "stratagems"
					end

					local k = hud_scale(i)

					if (HUD_MODE == "small" or i > OLD_MAX) and info.player_hud_pos then
						local want = design_pos(self, orig, i)
						local wx, wy = want.x / k, want.y / k
						local cur = info.player_hud_pos

						if math.abs((cur.x or 0) - wx) > POS_EPS or math.abs((cur.y or 0) - wy) > POS_EPS then
							info.player_hud_pos = nil
							self:destroy_gui_objects(info)
						end
					end

					local maps = self.map_hd_gui and self.map_hd_gui[i]

					with_scale(self, k, maps, orig_draw, self, dt, unit, vp, i, pos, health, inv, char, p, ...)

					if HUD_MODE == "rows" and i <= OLD_MAX then
						if info.state == "map" then
							info._hb8_map_h = info.target_height
						elseif info._hb8_map_h then
							local ch, th = info.current_height, info.target_height

							if type(ch) ~= "number" or type(th) ~= "number" or math.abs(ch - th) < MAP_SETTLE_EPS then
								info._hb8_map_h = nil
							end
						end
					end
				end
			end

			-- 本机玩家（键盘 / 手柄都算）名字栏更亮：名字字改成纯白、名字条底色调亮；非本机零开销直接调原版
			-- 参数照原版 lua__hud__hud.lua:1938（调用处 1465 行）：self, info, width, height, player, name, unit, health, force, color_slot
			if type(h.draw_rank_and_title) == "function" then
				local orig_rank = h.draw_rank_and_title

				h.draw_rank_and_title = function(self, info, width, height, player, name, unit, health, force, color_slot, ...)
					if not is_local_player(player) then
						return orig_rank(self, info, width, height, player, name, unit, health, force, color_slot, ...)
					end

					local s = HudSettings and HudSettings.settings and HudSettings.settings.player_hud
					local nb = s and s.title_info and s.title_info.name_bar
					local old_bar_color

					if type(nb) == "table" then
						self_bar_box = self_bar_box or QuaternionAux.box_elements({}, SELF_NAME_BAR_COLOR[1], SELF_NAME_BAR_COLOR[2], SELF_NAME_BAR_COLOR[3], SELF_NAME_BAR_COLOR[4])
						old_bar_color = nb.color
						nb.color = self_bar_box
					end

					local old_color = Color
					local prev_fn = orig_color_fn

					if old_color ~= nil and old_color ~= self_color_proxy then
						orig_color_fn = old_color
						Color = self_color_proxy
					end

					local res = { pcall(orig_rank, self, info, width, height, player, name, unit, health, force, color_slot, ...) }

					Color = old_color
					orig_color_fn = prev_fn

					if type(nb) == "table" then
						nb.color = old_bar_color
					end

					if not res[1] then
						error(res[2], 0)
					end

					return unpack(res, 2)
				end
			end

			-- 死了以后骷髅从人身上飞进面板：缩小时目标是缩小的面板，起点（设计坐标）先除回去
			if HUD_MODE == "small" and type(h.draw_kia_transition) == "function" then
				local orig_kia = h.draw_kia_transition

				h.draw_kia_transition = function(self, dt, info, i, at, ...)
					local k = hud_scale(i)

					if at then
						at.x, at.y = at.x / k, at.y / k
					end

					return with_scale(self, k, nil, orig_kia, self, dt, info, i, at, ...)
				end
			end

			-- 空位上的「按 A 加入」：原版不走 get_player_hud_pos，自己按 margin.x + (栏宽 + 间距) × (号 - 1) 算，
			-- 第 5 号起画到屏幕外（用户 2026-11-26 实测）。画这些空位时临时换 margin（缩小时连字一起缩），让字落在这一栏的位置。
			if type(h.pre_update_and_draw_hud) ~= "function" then
				return
			end

			local orig_pre = h.pre_update_and_draw_hud

			h.pre_update_and_draw_hud = function(self, dt, pads, vp, i, p, ...)
				if type(i) ~= "number" or type(p) ~= "table" or not p.player_go or p.player_go:exists() then
					return orig_pre(self, dt, pads, vp, i, p, ...)
				end

				local info = self.hud_info and self.hud_info[i]

				if type(info) == "table" then
					info._hb8_map_h = nil -- 人走了，不再算他开着地图
				end

				if HUD_MODE == "rows" and i <= OLD_MAX then
					return orig_pre(self, dt, pads, vp, i, p, ...)
				end

				local s = HudSettings.settings.player_hud
				local old_m, old_mm = s.margin, s.margin_menu
				local k = hud_scale(i)
				local ok, err = pcall(function()
					local pos = design_pos(self, orig, i)
					local x = pos.x / k - (panel_width(self, i) + s.spacing) * (i - 1)
					local m = Vector3Aux.box({}, Vector3(x, pos.y / k, 0))

					s.margin, s.margin_menu = m, m
				end)

				if not ok then
					s.margin, s.margin_menu = old_m, old_mm
					log("join text pos failed: " .. tostring(err))
				end

				local res = { pcall(with_scale, self, k, nil, orig_pre, self, dt, pads, vp, i, p, ...) }

				s.margin, s.margin_menu = old_m, old_mm

				if not res[1] then
					error(res[2], 0)
				end

				return unpack(res, 2)
			end
		end

		local function extend_settings(gs)
			if type(gs) ~= "table" or rawget(gs, "_hb8") then
				return
			end

			local cols, names = gs.player_colors, gs.player_names

			if type(cols) ~= "table" or type(names) ~= "table" then
				return
			end

			for k = 1, 4 do
				if cols[OLD_MAX + k] == nil then
					local c = COLORS[k]

					cols[OLD_MAX + k] = QuaternionAux.box_elements({}, c[1], c[2], c[3], c[4])
				end

				if names[OLD_MAX + k] == nil then
					names[OLD_MAX + k] = NAMES[k]
				end
			end

			gs._hb8 = true
		end

		-- 房间列表：开了 8 人房间的房主显示「n/8」，其他房间「n/4」（用户 2026-11-26：原来全显示 n/8，
		-- 原版房间 4 人时进不去、隐藏满员也藏不掉）。
		--   房主在房间数据末尾多写一格 hb8 = 1。房间数据是按位置用 | 隔开的一串，原版只认前 21 格，多的一格原版不看。
		--   列表里每个房间记一个上限 room["#MAX_PLAYERS"]（8 / 4）；房间列表「x/4」那条指令（eight_players.py ROOM_MAX）读它，
		--   进房前「本机几个人 > 4 - 房间人数」的检查、「隐藏满员房间」也按它算。
		local function room_max(room)
			return type(room) == "table" and room["#MAX_PLAYERS"] or OLD_MAX
		end

		local function extend_rooms(gs)
			if type(gs) ~= "table" or rawget(gs, "_hb8_rooms") then
				return
			end

			local rv, filters = gs.room_data_values, gs.multiplayer_filters

			if type(rv) ~= "table" or type(filters) ~= "table" then
				return
			end

			if rv.hb8 == nil then
				local n = #rv

				rv[n + 1] = "hb8"
				rv.hb8 = n + 1
			end

			-- 再多一格 hb8p：房里谁开了 8 人模式（见 mark_room）。只加在房间数据里，不加进好友状态
			if rv.hb8p == nil then
				local n = #rv

				rv[n + 1] = "hb8p"
				rv.hb8p = n + 1
			end

			-- 好友列表里的房间不读房间数据，读的是房里每个人的 Steam 好友状态（friends_data_values 这几格，
			-- 由 rpc_on_lobby_data_changed 从房间数据里抄）。这里也加一格 hb8，房间数据里的 hb8 就会跟着抄进去，
			-- 好友列表才认得出 8 人房间（2026-11-26 实测：好友视角 8 人房间显示 4/4、进不来）。原版只认自己那几格，多的不看。
			local fv = gs.friends_data_values

			if type(fv) == "table" and fv.hb8 == nil then
				local n = #fv

				fv[n + 1] = "hb8"
				fv.hb8 = n + 1
			end

			for _, f in ipairs(filters) do
				if f.name == "filter_hide_full_games" then
					f.filter_func = function(room, on)
						return on and type(room) == "table" and (room.num_players or 0) >= room_max(room)
					end
				end
			end

			gs._hb8_rooms = true
		end

		-- 房里谁开了 8 人模式，大家都要知道（2026-11-28 实机：房主闪退、房主换成别人以后，新房主只在「加入申请」时认人，
		-- 房里原来的人一个都不认得，一律当原版、按 4 人算，第 5 个人再也进不来，提示房间满了）。
		-- 房主把认得的人写进房间数据 hb8p（peer_id 末 6 位，逗号隔开，8 个人约 56 个字，房间数据是走网络发的，越短越稳），
		-- 房里每个人收到「房间数据变了」时记下来；以后谁接手当房主都认得。只记「开了」，不会把人记成原版。
		-- （PEER_TAIL / peer_tail / known_8p 在文件开头）
		local function lobby_members(lobby)
			local ok, members = pcall(lobby.members, lobby)

			return ok and type(members) == "table" and members or {}
		end

		local function modded_tails(lobby)
			local me = my_peer()
			local list = {}

			for _, p in ipairs(lobby_members(lobby)) do
				if p == me or known_8p(p) then
					list[#list + 1] = peer_tail(p)
				end
			end

			table.sort(list)

			return table.concat(list, ",")
		end

		local function learn_tails(str, lobby)
			if type(str) ~= "string" or type(lobby) ~= "table" then
				return 0
			end

			local want, n = {}, 0

			for tl in str:gmatch("[^,%s]+") do
				want[tl] = true

				-- 2026-11-28：成员表里暂时还没有的人也先记下末 6 位（刚进房时成员表常常没同步全）
				if #tl == PEER_TAIL and not G.tails[tl] then
					G.tails[tl] = true
					n = n + 1
				end
			end

			for _, p in ipairs(lobby_members(lobby)) do
				-- 他自己申请时说过是原版（false）就不改
				if want[peer_tail(p)] and G.peers[p] == nil then
					G.peers[p] = true
				end
			end

			return n
		end

		G.modded_tails, G.learn_tails = modded_tails, learn_tails

		-- 收到房主发来的房间数据（rpc_on_lobby_data_changed，四个状态各有一个）：记下 hb8p
		local function learn_room_string(str)
			local ng, gs = rawget(_G, "NetworkGlobal"), rawget(_G, "GameSettings")

			if type(str) ~= "string" or type(ng) ~= "table" or type(ng.data_string_to_table) ~= "function" or type(gs) ~= "table" then
				return
			end

			local data = ng.data_string_to_table(str, gs.room_data_values)
			local n = learn_tails(data.hb8p, ng.lobby)

			if n > 0 then
				log("learned " .. n .. " 8p peers from room data")
			end
		end

		local function wrap_room_data(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_roomdata") or type(cls.rpc_on_lobby_data_changed) ~= "function" then
				return
			end

			local orig = cls.rpc_on_lobby_data_changed

			cls.rpc_on_lobby_data_changed = function(self, sender, str, ...)
				pcall(learn_room_string, str)

				return orig(self, sender, str, ...)
			end
			cls._hb8_roomdata = true
		end

		-- 自己当房主：房间数据写上 hb8 = 1、hb8p = 房里开了 8 人模式的人（每 0.5 秒看一次；换房、房主迁移后也会补上）
		local function mark_room()
			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby

			if type(lobby) ~= "table" or type(lobby.data_table) ~= "table" or type(lobby.data) ~= "table" then
				return
			end

			local slot = lobby.data_table.hb8

			if slot == nil or not lobby:is_valid() or not lobby:is_host() then
				return
			end

			local changed = false

			if lobby.data[slot] ~= "1" then
				lobby:set_data("hb8", "1")
				changed = true
			end

			-- hb8p 排在 hb8 后面：房间数据是按顺序拼的（遇到空格子就停），hb8 必须先有
			local pslot = lobby.data_table.hb8p

			if pslot ~= nil then
				local list = modded_tails(lobby)

				if list == "" then
					list = " "
				end

				if lobby.data[pslot] ~= list then
					lobby:set_data("hb8p", list)
					changed = true
				end
			end

			if changed then
				-- 马上通知一次「房间数据变了」：房里每个人据此更新 Steam 好友状态（带上 hb8）、记下 hb8p。不叫的话要等原版 10 分钟一次的刷新
				pcall(lobby.update_room_values, lobby)
			end
		end

		-- 开游戏进主菜单时原版自动建的房间（state_main_menu），Steam 房间上限写死 4 台电脑，这一处没在 eight_players.py 改成 8
		-- （从多人菜单建房的两处改了）。第 5 台电脑连 Steam 房间都进不来，房主收不到申请（2026-11-26 实测）。
		-- 开了 8 人房间时，建房要 4 台的一律改成 8 台；谁能进还是照上面的规则管（有原版玩家就按 4 人）。
		local function wrap_create(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_create") or type(cls.create) ~= "function" then
				return
			end

			local orig = cls.create

			cls.create = function(self, n, ...)
				if n == OLD_MAX then
					n = 8
				end

				return orig(self, n, ...)
			end
			cls._hb8_create = true
		end

		local function wrap_rooms(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_rooms") then
				return
			end

			local f_room, f_friend = cls.extract_room_info, cls.extract_friend_room_info
			local f_draw, f_join = cls.draw_rooms_info, cls.trigger_join_dialog

			if type(f_room) ~= "function" or type(f_friend) ~= "function" or type(f_draw) ~= "function" or type(f_join) ~= "function" then
				return
			end

			cls.extract_room_info = function(self, name, data, ...)
				local room = f_room(self, name, data, ...)

				if type(room) == "table" then
					local ok, t = pcall(NetworkGlobal.data_string_to_table, data, GameSettings.room_data_values)

					room["#MAX_PLAYERS"] = ok and type(t) == "table" and t.hb8 == "1" and 8 or OLD_MAX
				end

				return room
			end

			-- 好友列表：第 3 个参数是好友状态解开的表，开了 8 人房间的人状态里带 hb8（见 extend_rooms）；没带的按 4
			cls.extract_friend_room_info = function(self, name, info, ...)
				local room = f_friend(self, name, info, ...)

				if type(room) == "table" then
					room["#MAX_PLAYERS"] = type(info) == "table" and info.hb8 == "1" and 8 or OLD_MAX
				end

				return room
			end

			-- 画之前补齐：每个房间都要有上限（那条指令直接读它，缺了会显示空）
			cls.draw_rooms_info = function(self, ...)
				if type(self.displayable_rooms) == "table" then
					for _, room in ipairs(self.displayable_rooms) do
						if type(room) == "table" and room["#MAX_PLAYERS"] == nil then
							room["#MAX_PLAYERS"] = OLD_MAX
						end
					end
				end

				return f_draw(self, ...)
			end

			-- 原版：本机人数 > 4 - 房间人数 就说满了。8 人房间临时把人数减 4，等于按 8 - 房间人数算
			cls.trigger_join_dialog = function(self, ...)
				local room = type(self.displayable_rooms) == "table" and self.displayable_rooms[self.selected_room]
				local n = type(room) == "table" and room.num_players

				if type(n) ~= "number" or room_max(room) == OLD_MAX then
					return f_join(self, ...)
				end

				room.num_players = n - (room_max(room) - OLD_MAX)

				local res = { pcall(f_join, self, ...) }

				room.num_players = n

				if not res[1] then
					error(res[2], 0)
				end

				return unpack(res, 2)
			end
			cls._hb8_rooms = true
		end

		-- 装备界面画哪 4 栏：大家都在 1～4 号时照原版 {1, 2, 3, 4}；有人在 5～8 号时自己的栏在前，再补别人、空位
		local function loadout_order(self)
			local players = self.parent and self.parent.players

			if type(players) ~= "table" then
				return nil
			end

			local own, other, empty = {}, {}, {}
			local high = false

			for i, pl in ipairs(players) do
				local go = pl.player_go

				if go and go:exists() then
					if i > OLD_MAX then
						high = true
					end

					if go:owned() then
						own[#own + 1] = i
					else
						other[#other + 1] = i
					end
				else
					empty[#empty + 1] = i
				end
			end

			if not high then
				return nil
			end

			-- 自己的栏全部放进去（键盘 + 4 个手柄 = 本机最多 5 人，第 5 栏画在屏幕右边缘外一点，但选的装备照样发出去）。
			-- 2026-11-26 用户定：别人不再占整栏，画成小卡片排在剩下几栏的位置（draw_cards）；本机占满 4 栏时没地方，照以前补满 4 栏
			local order = {}

			for _, i in ipairs(own) do
				order[#order + 1] = i
			end

			if #own > 0 and #own < OLD_MAX then
				return order, other
			end

			for _, list in ipairs({ other, empty }) do
				for _, i in ipairs(list) do
					if #order < OLD_MAX then
						order[#order + 1] = i
					end
				end
			end

			return order
		end

		-- 队友小卡片（2026-11-26 用户：「8 个人……选装备界面……自己的整栏 + 7 张队友小卡片」；
		--   原版画 4 栏，第 5～8 人的装备界面以前只能看到 3 个别人）。只在有人坐 5～8 号时画，大家都在 1～4 号（含所有原版房间）照原版。
		--   位置：原版栏的坐标（x = 96 + 280 × (栏 - 1)，y 从 86 起，向上约 500 高）里，自己占前几栏，剩下的栏从上往下叠卡片。
		--   内容：颜色条、军衔、名字；主武器和 4 个战略配备图标（随机配装显示随机图标）；选好了没有（原版的「已完成 / 选择中」字样）。
		--   数据直接从这个人的 player_go 读（原版画栏时也是这么同步的），用这个人自己那份 hd_gui（原版建了 8 份，没画栏的人闲着）。
		local CARD_TOP = 500
		local CARD_GAP = 8
		local CARD_W = 248
		local CARD_FULL = 106 -- 放得下状态那一行的最小高度
		local CARD_MAX = 132

		local function card_slots(n_cards, n_own)
			local cols = OLD_MAX - n_own
			local per = math.ceil(n_cards / cols)
			local h = math.floor((CARD_TOP - (per - 1) * CARD_GAP) / per)

			return cols, per, math.min(h, CARD_MAX)
		end

		local function draw_card(self, gui, go, x, y, h, layer)
			local old_clip = gui.clip_region

			if old_clip then
				gui:set_clip_region(nil)
			end

			gui:move(Vector3(x, y, 0))

			local done = go:get("loadout_done") and true or false

			self:draw_player_panel(gui, h - 11, CARD_W, Color(done and 200 or 140, 255, 255, 255), layer)

			local rgba = { Quaternion.to_elements(QuaternionAux.unbox(GameSettings.player_colors[go:get("index")])) }
			local bar = HudSettings.settings.player_hud.hud_heights.color_bar

			gui:image("hud_icon_color_gradient_01", Vector3(0, h - bar - 1, layer + 1), Vector2(CARD_W - 2, bar),
				ColorAux.from_table(rgba), Vector2(0, 0), Vector2(0.99, 1))

			-- 军衔 + 名字（太长就缩字号，和原版栏头一样）
			local name = go:get("name") or ""
			local rank = ProgressionSettings.get_rank(go:get("xp") or 0)

			gui:set_current_font("body")

			local size = FontSettings.fonts.body.font_size

			while size > 8 and CARD_W - 40 < gui:get_text_extents(name, nil, size, true) do
				size = size - 1
			end

			local name_y = h - bar - 26
			local full = h >= CARD_FULL
			local name_color = Color(255, 178, 178, 178)

			if not full and done then
				name_color = Color(255, 150, 230, 150) -- 放不下状态行时，选好了的名字变绿
			end

			if rank and rank.icon then
				gui:image(rank.icon, Vector3(4, name_y - 2, layer + 10), Vector2(24, 24))
			end

			gui:text(name, Vector3(32, name_y, layer + 10), name_color, nil, size)

			-- 主武器 + 战略配备图标
			local icon_y = name_y - 46

			if go:get("using_random_loadout") then
				gui:image("loadout_random", Vector3(8, icon_y, layer + 10), Vector2(40, 40))
			else
				local wi = go:get("primary_weapon_index") or 0
				local w = wi > 0 and LoadoutSettings.primary_weapon[wi]

				if w and w.icon then
					gui:image(w.icon, Vector3(6, icon_y + 2, layer + 10), Vector2(82, 36))
				end

				local slot = 0

				for id = #LoadoutSettings.static_stratagems + 1, LoadoutSettings.nr_of_stratagem_slots do
					local si = go:get("stratagem" .. tostring(id) .. "_index") or 0
					local s = si > 0 and LoadoutSettings.stratagems[si]

					if s then
						MenuScreenBase:draw_stratagem_icon(nil, gui, s, go:get("stratagem" .. tostring(id) .. "_upgrade") or 0,
							Vector3(96 + slot * 38, icon_y + 2, layer + 10), Vector2(36, 36))
					end

					slot = slot + 1
				end
			end

			if full then
				local text = LocalizationManager:string(done and "loadout_client_loadout_done" or "loadout_client_loadout_in_progress")

				gui:text(text, Vector3(8, icon_y - 22, layer + 10), done and Color(255, 150, 230, 150) or Color(255, 178, 178, 178), nil,
					FontSettings.fonts.body.font_size - 2)
			end

			gui:move(Vector3.zero())

			if old_clip then
				gui:set_clip_region(old_clip)
			end
		end

		local function draw_cards(self, own, others, layer)
			if type(self.hd_gui) ~= "table" then
				return
			end

			local players = self.parent.players
			local cards = {}

			for _, i in ipairs(others) do
				local go = players[i] and players[i].player_go

				if go and go:exists() and self.hd_gui[i] then
					cards[#cards + 1] = i
				end
			end

			if #cards == 0 then
				return
			end

			local _, per, h = card_slots(#cards, #own)
			local base = 86 + (1 - self.parent.gui_manager.ui_scale_user) * 320

			for k, i in ipairs(cards) do
				local col = #own + 1 + math.floor((k - 1) / per)
				local row = (k - 1) % per
				local x = 96 + 280 * (col - 1)
				local y = base + CARD_TOP - (row + 1) * h - row * CARD_GAP

				draw_card(self, self.hd_gui[i], players[i].player_go, x, y, h, layer or 0)
			end
		end

		G.card_slots = card_slots

		local DEFAULT_ORDER = { 1, 2, 3, 4 }

		local function wrap_loadout(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_order") or type(cls.update) ~= "function" then
				return
			end

			local orig = cls.update

			cls.update = function(self, dt, layer, ...)
				local ok, order, others = pcall(loadout_order, self)

				if not ok then
					log("loadout order error: " .. tostring(order))
				end

				rawset(_G, "favorite_loadout_index", ok and order or DEFAULT_ORDER)

				local res = { orig(self, dt, layer, ...) }

				if ok and others then
					local fine, err = pcall(draw_cards, self, order, others, layer)

					if not fine and not G.card_err then
						G.card_err = true -- 只记一次
						log("loadout cards error: " .. tostring(err))
					end
				end

				return unpack(res)
			end
			cls._hb8_order = true
		end

		-- 原版只给 4 个人留了位置、8 人房间会闪退的两处（2026-11-28 用户实机闪退，闪退报告 + 原版源码对上）：
		-- ① 成就：TrophyManager.set_players 里 player_kill_infos 只建 4 格。5～8 号在「自己电脑管的敌人」身上用枪击杀时，
		--    on_enemy_killed 对第 5 格取长度（#nil）闪退。补到 8 格（只是记击杀数给「一次杀 7 个」成就用，不上网络）。
		-- ② 飞船 NPC 对话：dialogue_queues / next_dialogue_ids 只建 4 格，任务结束回飞船建对话队列时第 5 号拿到 nil → pairs 闪退；
		--    第 5 号走过去按交互也会对 nil 取下标。这里不能补格子：notices 是 uint4 网络字段、next_dialogue_ids 是网络数组，
		--    多出来的位发不出去。所以 5～8 号不进 NPC 对话：建队列时跳过他们，按交互不理（角色等 1.4 秒自己回到站立，
		--    character_state_dialogue 18-57 行）。NPC 对话只是飞船上的剧情台词，不影响解锁和经验。
		local function pad_kill_infos(self)
			local infos = type(self) == "table" and rawget(self, "player_kill_infos")

			if type(infos) == "table" then
				for i = #infos + 1, MAX do
					infos[i] = {}
				end
			end
		end

		local function wrap_trophy(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_trophy") or type(cls.set_players) ~= "function" or type(cls.update) ~= "function" then
				return
			end

			local set_players, update = cls.set_players, cls.update

			cls.set_players = function(self, ...)
				local res = { set_players(self, ...) }

				pad_kill_infos(self)

				return unpack(res)
			end
			-- 挂上之前就建好的 4 格表，下一帧也补上
			cls.update = function(self, ...)
				pad_kill_infos(self)

				return update(self, ...)
			end
			cls._hb8_trophy = true
		end

		-- 去掉 5～8 号（数字键 > 4）的那几项；没有就原样返回
		local function first_four(list)
			if type(list) ~= "table" then
				return list
			end

			local over = false

			for k in pairs(list) do
				if type(k) == "number" and k > OLD_MAX then
					over = true

					break
				end
			end

			if not over then
				return list
			end

			local out = {}

			for k, v in pairs(list) do
				if not (type(k) == "number" and k > OLD_MAX) then
					out[k] = v
				end
			end

			return out
		end

		local function npc_args(state, command, data)
			if command == "interact" then
				local who = type(data) == "table" and data.interacting_unit or data
				local info = who ~= nil and type(state.player_unit_info) == "table" and state.player_unit_info[who]

				if type(info) == "table" and (tonumber(info.player_id) or 0) > OLD_MAX then
					return false
				end
			elseif command == "create_dialogue_queues" or command == "add_category_to_queue" then
				if type(data) == "table" then
					local pi = first_four(data.player_info)

					if pi ~= data.player_info then
						local copy = {}

						for k, v in pairs(data) do
							copy[k] = v
						end

						copy.player_info = pi

						return true, copy
					end
				end
			elseif command == "create_single_dialogue_queue" then
				if type(data) == "table" and (tonumber(data.player_id) or 0) > OLD_MAX then
					return false
				end
			elseif command == "queue_all_dialogues" then
				return true, first_four(data)
			end

			return true, data
		end

		local function wrap_npc(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_npc") or type(cls.command_master) ~= "function" then
				return
			end

			local orig = cls.command_master

			cls.command_master = function(self, unit, context, command, data, ...)
				local state = type(context) == "table" and context.state

				if type(state) == "table" then
					local ok, go, new_data = pcall(npc_args, state, command, data)

					if not ok then
						if not G.npc_err then
							G.npc_err = true -- 只记一次
							log("npc dialogue guard error: " .. tostring(go))
						end
					elseif not go then
						return
					else
						data = new_data
					end
				end

				return orig(self, unit, context, command, data, ...)
			end
			cls._hb8_npc = true
		end

		-- 结算界面 5～8 人（2026-11-28 用户定：「五个人居中，如果多人就变窄挤一块，不多人就正常，跟普通没开 mod 的玩家也正常能玩」）。
		-- 原版 StateMissionEnd.draw_player_stats（state_mission_end 1424 行）第 n 栏放在 x = 96 + 280×(n−1)、底边离下 92，栏宽 248；
		-- 4 栏左右各留 96 正好居中，第 5 栏起跑到屏幕右边外面。
		-- 4 人及以下一律不动（和原版一模一样）。5 人起：每栏按同一个比例缩小，缩到正好放进 RESULT_W 宽（放得下就不缩），整排居中，底边和原版对齐。
		-- 缩放用原版 GuiManager 自带的 begin_scale（foundation/lua/gui/gui_manager：位置、大小、字号一起乘），
		-- 挪位置用 begin_group（加在缩放前的坐标上）。推导：GuiManager.calculate_pos 里横向相对屏幕中心 = 缩放 ×（坐标 + 偏移），
		-- 和 ui_scale_user 无关；纵向从下往上算，缩放以屏幕中心为准，要补回 dy 才能让底边不往上飘。
		local RESULT_PITCH = 280 -- 原版每栏间距
		local RESULT_PANEL = 248 -- 原版栏宽
		local RESULT_BOTTOM = 92 -- 原版底边离下
		local RESULT_W = 1200 -- 【暂定】5 人起整排最多占多宽（设计宽 1280，两边各留 40），等实机截图再调

		local function results_slot(self, idx)
			local n, slot = 0, nil

			for i, p in ipairs(type(self.players) == "table" and self.players or {}) do
				if type(p) == "table" and p.player_go and p.player_go:exists() then
					n = n + 1

					if i == idx then
						slot = n
					end
				end
			end

			return n, slot
		end

		G.results_slot = results_slot

		-- 第 slot 栏（共 n 栏）：返回 缩放、横向偏移、纵向偏移（都是缩放前的设计坐标）。col = 原版拿来算位置的栏号，bottom 默认用结算界面底边
		local function results_place(n, slot, col, user, bottom)
			local k = math.min(1, RESULT_W / ((n - 1) * RESULT_PITCH + RESULT_PANEL))
			-- 原版这一栏左边（相对屏幕中心）= 280×(col−1) − 544；要的位置：第 slot 栏中心 = (slot − (n+1)/2) × 280 × k（缩放后），
			-- 换回缩放前坐标再减去栏的半宽 124
			local dx = RESULT_PITCH * (slot - col) + RESULT_PITCH / 2 * (OLD_MAX - n)
			local u = (type(user) == "number" and user > 0) and user or 1
			local b = type(bottom) == "number" and bottom or RESULT_BOTTOM
			local dy = (b - 360 * (1 - k) / u) / k - b

			return k, dx, dy
		end

		G.results_place = results_place

		local function wrap_results(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_results") or type(cls.draw_player_stats) ~= "function" then
				return
			end

			local orig = cls.draw_player_stats

			cls.draw_player_stats = function(self, idx, player, a, b, c, col, ...)
				local gm = type(self) == "table" and self.gui_manager
				local ok, n, slot = pcall(results_slot, self, idx)

				if not ok or n <= OLD_MAX or not slot or type(col) ~= "number" or type(gm) ~= "table" or gm.ignore_scale
					or type(gm.begin_scale) ~= "function" or type(gm.begin_group) ~= "function" then
					return orig(self, idx, player, a, b, c, col, ...)
				end

				local k, dx, dy = results_place(n, slot, col, gm.ui_scale_user)
				local old_h, old_v = gm.scale_horizontal, gm.scale_vertical

				gm:begin_scale(k, k)
				gm:begin_group(dx, dy)

				local res = { pcall(orig, self, idx, player, a, b, c, col, ...) }

				gm:end_group()
				gm.scale_horizontal, gm.scale_vertical = old_h, old_v

				if not res[1] then
					error(res[2], 0)
				end

				return unpack(res, 2)
			end
			cls._hb8_results = true
		end

		-- 加载界面 5～8 人（【用户 2026-11-29】：「落地前的加载界面人多时显示不全、被挤到后面。改成和结算画面一样的排法，自适应居中。」）。
		-- 原版 StateMissionStart.draw_player_hud（lua__states__state_mission_start.lua:1341-1422）同样按 x = 96 + 280×(col−1) − 640、
		-- "center"/"bottom"、名牌宽 248 摆每一栏，底边离下 54（1343 行）；4 人及以下不动，5～8 人和结算界面共用 RESULT_W 缩小居中。
		-- 回放（netplay.lua，HellBoxNetPlayState.active 为真）自己挂了第二排，回放期间这里不动。
		local LOADING_BOTTOM = 54 -- 【源码】lua__states__state_mission_start.lua:1343（原版加载界面名牌底边离下）

		local function loading_count(self)
			local list = type(self) == "table" and self.active_players

			if type(list) ~= "table" then
				return 0
			end

			local n = 0

			for _, info in ipairs(list) do
				if type(info) == "table" then
					n = n + 1
				end
			end

			return n
		end

		local function wrap_mission_start(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_loading") or type(cls.draw_player_hud) ~= "function" then
				return
			end

			local orig = cls.draw_player_hud

			cls.draw_player_hud = function(self, col, info, ...)
				local np = rawget(_G, "HellBoxNetPlayState")

				if type(np) == "table" and np.active then
					return orig(self, col, info, ...)
				end

				local gm = type(self) == "table" and self.gui_manager
				local ok, n = pcall(loading_count, self)

				if not ok or n <= OLD_MAX or type(col) ~= "number" or col < 1 or col > n or type(gm) ~= "table" or gm.ignore_scale
					or type(gm.begin_scale) ~= "function" or type(gm.begin_group) ~= "function" or type(gm.end_group) ~= "function" then
					return orig(self, col, info, ...)
				end

				local k, dx, dy = results_place(n, col, col, gm.ui_scale_user, LOADING_BOTTOM)
				local old_h, old_v = gm.scale_horizontal, gm.scale_vertical

				gm:begin_scale(k, k)
				gm:begin_group(dx, dy)

				local res = { pcall(orig, self, col, info, ...) }

				pcall(gm.end_group, gm)
				gm.scale_horizontal, gm.scale_vertical = old_h, old_v

				if not res[1] then
					error(res[2], 0)
				end

				return unpack(res, 2)
			end
			cls._hb8_loading = true
		end

		-- 原版 DifficultySettings.difficulty_points_scale 只有 1～4 人（1, 1.5, 1.75, 2），遭遇战按房里人数取倍数
		-- （encounter_manager 310 行 → difficulty_settings 178 行）；5 人起取到 nil，算术报错闪退（2026-11-28 房主实机闪退）。
		-- 【暂定】5～8 人照最后一档的涨法每多一人 +0.25：2.25 / 2.5 / 2.75 / 3，等用户实测定
		local DIFF_SCALE_EXTRA = { 2.25, 2.5, 2.75, 3 }

		local function extend_difficulty(ds)
			local scale = type(ds) == "table" and rawget(ds, "difficulty_points_scale")

			if type(scale) ~= "table" then
				return
			end

			for k = 1, 4 do
				if scale[OLD_MAX + k] == nil then
					scale[OLD_MAX + k] = DIFF_SCALE_EXTRA[k]
				end
			end
		end

		local function hook_all()
			-- 这两个防闪退的放最前、各自 pcall：后面哪一步出错也不能让它们挂不上
			pcall(wrap_trophy, rawget(_G, "TrophyManager"))
			pcall(wrap_npc, rawget(_G, "InteractableNpcDialogueComponent"))
			pcall(wrap_results, rawget(_G, "StateMissionEnd"))
			pcall(wrap_mission_start, rawget(_G, "StateMissionStart"))
			pcall(extend_difficulty, rawget(_G, "DifficultySettings"))

			for _, name in ipairs({ "StateGame", "StateMenu", "StateMissionStart", "StateMissionEnd" }) do
				pcall(wrap_room_data, rawget(_G, name))
			end
			mark_engine_hash()
			extend_settings(rawget(_G, "GameSettings"))
			extend_rooms(rawget(_G, "GameSettings"))
			wrap_rooms(rawget(_G, "MenuScreenCampaignMultiplayer"))
			wrap_create(rawget(_G, "NetworkRoom"))

			local ok, err = pcall(mark_room)

			if not ok and not G.room_err then
				G.room_err = true -- 只记一次，别每 0.5 秒刷屏
				log("mark room failed: " .. tostring(err))
			end
			wrap_hud(rawget(_G, "Hud"))
			wrap_loadout(rawget(_G, "MenuScreenLoadout"))
			wrap_respawn(rawget(_G, "StateGame"))
			pcall(ensure_pod_settings)
			pcall(wrap_pod_menu, rawget(_G, "StateMenu"))
			pcall(wrap_drop_pod, rawget(_G, "DropPodComponent"))
			pcall(wrap_seat, rawget(_G, "SeatComponent"))

			for name, tag in pairs({ StateGame = "game", StateMenu = "menu", StateMissionStart = "mission_start", StateMissionEnd = "mission_end" }) do
				local cls = rawget(_G, name)

				wrap_join(cls, tag)
				wrap_add_local(cls, tag)
			end
		end

		local ok, err = pcall(hook_all)

		if not ok then
			log("hook error: " .. tostring(err))
		end

		local wm = rawget(_G, "WorldManager")

		if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.tick then
			local orig = wm.update
			local next_check = 0

			G.tick = function(self, ...)
				local t = Application.time_since_launch()

				if t >= next_check then
					next_check = t + 0.5

					local ok2, err2 = pcall(hook_all)

					if not ok2 then
						log("hook error: " .. tostring(err2))
					end
				end

				return orig(self, ...)
			end
			wm.update = G.tick
		end

		log("8 players on, hud " .. HUD_MODE .. (COMPACT and " + compact" or "") .. (HB_ONLY and ", hellbox only" or ""))
	end
end
