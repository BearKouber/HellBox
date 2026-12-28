-- [hellbox 8p] 13 人房间（原 HD1-039 8 人拓展升级至 13 人）。由 build.py 追加到 character_state_machine 末尾。
-- 只有「多人」页开关打开时才生效（编译时填 "@HELLBOX_8P@"）；那时 eight_players.py 也把原版脚本里玩家数的 4 改成了 13。
--
-- 规则（用户定）：
-- ① 三级版本自动兼容：房间里有原版玩家就按 4 人房；没有原版但有老版 8 人玩家就按 8 人房；全员新版 13 人才能进到 13 人。
--    原版游戏只有 4 个位置，老版 8 人只有 8 个位置，出现超出对方数组上限的槽位会导致对方闪退；所以低版本玩家进门要求高位全空。
--    开启多人拓展后默认启用「只让 HellBox 玩家进」（@HELLBOX_8P_ONLY@ 恒为 "1"），不带 |hb8 的原版无 MOD 玩家一律拦下；飞船出发舱额外座位有人时也按对方上限拦下低版本玩家。
--    怎么认：新版客户端在 engine_hash 后同时带 |hb8|hb13（这样进老版 8 人房主也能被认出），老版只带 |hb8，原版不带。
-- ② 救援一次最多复活 4 个人：救援消息 rpc_on_respawn 的名单只有 4 格，先救死得早的，多出来的人等下一次救援。
-- ③ 出发舱自适应：飞船里 4 个舱，底层网络协议支持每舱最多 4 座（4 × 4 = 16，满足 13 人）。
--    按房内当前人数自适应每舱上限 ceil(人数 / 4)（1～4 人每舱 1 人、5～8 人每舱 2 人、9～12 人每舱 3 人、13 人每舱 4 人），
--    同时受房间最低客户端版本保护（含原版限每舱 1 人、含老版 8 人限每舱 2 人），全员进舱后触发原版倒计时 3 秒出发。
-- ④ 第 5～13 人（并预留至 15）：补颜色、默认名字与原版规律递增的遭遇战难度倍率（每人 +0.25）；
--    面板支持多排（1～4 原版、5～8 原尺寸两排、9～13 缩小版两排居中）与小号模式（1～8 单排、9～13 小号两排），均支持开地图避让、省略显示与本机高亮；
--    加载画面与结算画面 5～8 人单排居中、9～13 人自动两排居中。
-- ⑤ 装备界面只有 4 栏：有人在 5～13 号时，每台电脑先画自己的栏（本机 2P 也算），其余队友画成小卡片。
-- ⑥ 关闭 HellBox 时（HellBoxAlive.off()）多人拓展不生效：建房 / 入房 / 本地加人 / 房间列表 / 好友列表 / engine_hash / 房间数据
--    均退回原版 4 人规则（<=4 人且无额外出发舱座位时也不再拦无 MOD 玩家）；防闪退保护（成就 / NPC / 结算 / 难度表 / HUD / 已有高槽位）
--    继续保留，确保 5～13 人局中途关闭 HellBox 或观看多人回放时不闪退。
do
	local G = HellBox8P or {}

	HellBox8P = G
	G.on = "@HELLBOX_8P@" == "1"

	if G.on then
		local SIG = "|hb8"
		local SIG13 = "|hb13"
		local HB_ONLY = "@HELLBOX_8P_ONLY@" == "1" -- 【用户 2026-11-29】「只让 HellBox 玩家进」开关，编译时由 build.py 替换
		local DEV_BUILD = "@HELLBOX_DEV_BUILD@" == "1" -- 【用户 2026-12-28】全数据版隐藏开关编译门控（公开版恒为 false）
		local OLD_MAX = 4 -- 原版游戏的位置数
		local V8_MAX = 8 -- 老版 8 人 MOD 的位置数
		local MAX = 13 -- 新版上限（底层 uint4 协议支持至 15）
		local ROW_GAP = 16 -- 两排面板之间的空隙（设计尺寸 1280×720 下的像素）
		local pod_extra_busy -- 前置声明，实现在下方「出发舱」段

		-- 第 5～15 人颜色（5～8 沿用红、白、青、粉；9～13 紫、莱姆绿、琥珀、靛蓝、珊瑚；14～15 薄荷、银蓝兜底）
		local COLORS = {
			{ 255, 196, 72, 60 },
			{ 255, 214, 214, 214 },
			{ 255, 64, 172, 190 },
			{ 255, 212, 112, 156 },
			{ 255, 156, 108, 208 },
			{ 255, 154, 202, 72 },
			{ 255, 208, 156, 86 },
			{ 255, 92, 126, 208 },
			{ 255, 214, 134, 116 },
			{ 255, 98, 196, 152 },
			{ 255, 146, 170, 186 }
		}
		local NAMES = {
			"E. Eriksson", "F. Moreau", "G. Tanaka", "H. Novak",
			"I. Kowalski", "J. Rossi", "K. Patel", "L. Silva", "M. Lind",
			"N. Sato", "O. Weber"
		}

		G.max_players = MAX
		G.peers = G.peers or {} -- 兼容旧字段：peer_id -> true（>=8p）/ false（原版 4p）
		G.peer_cap = G.peer_cap or {} -- 房主/客机精确记录：peer_id -> 13 / 8 / 4
		-- 房间数据 hb8p / hb13p 里出现过的 peer_id 末 6 位（房主迁移后仍能精确区分 13p / 8p / 原版）
		G.tails = G.tails or {}
		G.tails13 = G.tails13 or {}

		local PEER_TAIL = 6

		local function peer_tail(p)
			return type(p) == "string" and p:sub(-PEER_TAIL) or nil
		end

		-- 返回该玩家的精确容量上限（13 / 8 / 4）：本人申请时声明的为准，没声明过再看房间数据末 6 位名单
		local function peer_cap(p)
			local cap = G.peer_cap[p]

			if type(cap) == "number" then
				return cap
			end

			local v = G.peers[p]

			if v == false then
				return OLD_MAX
			end

			local tl = peer_tail(p)

			if tl ~= nil and G.tails13[tl] == true then
				return MAX
			end

			if v == true or (tl ~= nil and G.tails[tl] == true) then
				return V8_MAX
			end

			return OLD_MAX
		end

		-- 这个人至少开了 8 人模式吗（兼容旧调用）
		local function known_8p(p)
			return peer_cap(p) >= V8_MAX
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

		local function app_alive()
			local a = rawget(_G, "HellBoxAlive")

			if type(a) == "table" and type(a.on) == "function" and a.on() ~= true then
				return false
			end

			return true
		end

		local function allow_plain_join_on()
			if not DEV_BUILD or not app_alive() then
				return false
			end

			local opts = rawget(_G, "HellBoxOptions")

			return type(opts) == "table" and opts.allow_plain_join == true
		end

		local function legacy_host_mp()
			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby

			if type(lobby) ~= "table" or type(lobby.data_table) ~= "table" or type(lobby.data) ~= "table" then
				return false
			end

			if type(lobby.is_valid) ~= "function" or type(lobby.is_host) ~= "function" then
				return false
			end

			local ok_v, valid = pcall(lobby.is_valid, lobby)

			if not (ok_v and valid) then
				return false
			end

			local ok_h, host = pcall(lobby.is_host, lobby)

			if not ok_h or host then
				return false
			end

			local s13 = lobby.data_table.hb13
			local s8 = lobby.data_table.hb8

			return (s13 ~= nil and lobby.data[s13] == "1") or (s8 ~= nil and lobby.data[s8] == "1")
		end

		local function hb_alive()
			if not app_alive() then
				return false
			end

			-- 2026-11-30：多人拓展改为热切换，读取 HellBoxOptions.eight_players（关着时按原版 4 人运行）
			-- 2026-12-03：跟随房主（HellBoxFollow.get("eight_players", local_on)）；客机进老版 8/13 人房时也兼容跟随
			local opts = rawget(_G, "HellBoxOptions")
			local local_on = type(opts) ~= "table" or opts.eight_players == true
			local fl = rawget(_G, "HellBoxFollow")

			if type(fl) == "table" and type(fl.get) == "function" then
				local v, from_host = fl.get("eight_players", local_on)

				if from_host then
					return v == true
				end

				if type(fl.is_guest) == "function" and fl.is_guest() then
					return legacy_host_mp()
				end
			end

			return local_on
		end

		G.effective = hb_alive
		G.app_alive = app_alive

		local function strip_engine_sig(eh)
			if type(eh) ~= "string" then
				return eh
			end

			local s = eh

			while true do
				if s:sub(-#SIG13) == SIG13 then
					s = s:sub(1, -#SIG13 - 1)
				elseif s:sub(-#SIG) == SIG then
					s = s:sub(1, -#SIG - 1)
				else
					break
				end
			end

			return s
		end

		local function mark_engine_hash()
			local eh = rawget(_G, "BUILD_ENGINE_HASH")

			if type(eh) ~= "string" then
				return
			end

			if G.base_engine_hash == nil then
				G.base_engine_hash = strip_engine_sig(eh)
			end

			-- 只要本机开着 HellBox 且装了 13 人核心，就带 |hb8|hb13 声明自己能进 13 人房（客机不用自己先开 13 人开关就能进房主的 13 人房）
			local want = app_alive() and (G.base_engine_hash .. SIG .. SIG13) or G.base_engine_hash

			if eh ~= want then
				rawset(_G, "BUILD_ENGINE_HASH", want)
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

		local function safe_pod_cap_for(min_cap)
			if min_cap <= OLD_MAX then
				return 1
			elseif min_cap <= V8_MAX then
				return 2
			end

			return 4
		end

		-- 数房间里的位置。skip_peer：这个人自己预留的空位不算（他正要把本地玩家放进去）
		-- 返回：占了几个位置、最高被占槽位号、房内非本机玩家的最低容量上限（4 / 8 / 13）
		local function scan(self, skip_peer)
			local me = my_peer()
			local used, max_slot, min_cap = 0, 0, MAX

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

					if i > max_slot then
						max_slot = i
					end
				end

				if peer ~= nil and peer ~= me then
					local c = peer_cap(peer)

					if c < min_cap then
						min_cap = c
					end
				end
			end

			return used, max_slot, min_cap
		end

		local function parse_join_cap(engine_hash)
			if type(engine_hash) ~= "string" then
				return OLD_MAX
			end

			if engine_hash:find(SIG13, 1, true) ~= nil then
				return MAX
			end

			if engine_hash:find(SIG, 1, true) ~= nil then
				return V8_MAX
			end

			return OLD_MAX
		end

		local function wrap_join(cls, tag)
			if type(cls) ~= "table" or rawget(cls, "_hb8_join") or type(cls.rpc_on_join_request) ~= "function" then
				return
			end

			local orig = cls.rpc_on_join_request

			cls.rpc_on_join_request = function(self, peer, game_hash, engine_hash, np_id, num_local, ...)
				if is_host() then
					local alive = hb_alive()
					local pcap = parse_join_cap(engine_hash)
					local ok, deny_reason = pcall(function()
						G.peer_cap[peer] = pcap
						G.peers[peer] = pcap >= V8_MAX

						local used, max_slot, min_cap = scan(self)
						local n = used + (tonumber(num_local) or 1)

						if not alive then
							-- HellBox 已关闭：多人拓展不生效，按原版 4 人运行
							if n > OLD_MAX then
								return "hb_off_full"
							end

							if pod_extra_busy and pod_extra_busy(1) then
								return "pod_busy"
							end

							if max_slot > OLD_MAX then
								return "hb_off_high_slot"
							end

							return nil
						end

						if n > MAX then
							return "full_max"
						end

						if pcap <= OLD_MAX then
							if HB_ONLY and not allow_plain_join_on() then
								return "hb_only"
							end

							if pod_extra_busy and pod_extra_busy(1) then
								return "pod_busy"
							end

							if max_slot > OLD_MAX or n > OLD_MAX then
								return "full"
							end

							return nil
						end

						if pcap < MAX then
							local pod_limit = safe_pod_cap_for(pcap)

							if pod_extra_busy and pod_extra_busy(pod_limit) then
								return "pod_busy"
							end

							if max_slot > pcap then
								return "full"
							end
						end

						-- 2026-12-04（批次 0c）：房间本身的上限（房里有老版 8 人玩家时是 8）已经坐满 = 真满，发「房间已满」；
						-- 只是对方自己的版本上限不够才发「版本不符」（谁能进不变，只改提示）
						local room_cap = math.min(min_cap, MAX)

						if n > room_cap then
							return "full_room"
						end

						local eff_cap = math.min(room_cap, pcap)

						if n > eff_cap then
							return "full"
						end

						return nil
					end)

					if not ok then
						log(tag .. " join check error, deny: " .. tostring(deny_reason))
					end

					if not ok or deny_reason then
						-- 2026-12-04（批次 0d，用户定）：出发舱额外座位有人（pod_busy）、HellBox 关着时高号位有人（hb_off_high_slot）
						-- 也是「房间已满」（最新版的人来了也进不去）；只有拦原版 / 老版本、检查出错才是「版本不符」
						local rpc_reason = (ok and (deny_reason == "full_max" or deny_reason == "full_room" or deny_reason == "hb_off_full"
							or deny_reason == "pod_busy" or deny_reason == "hb_off_high_slot"))
							and "network_join_denied_game_full" or "network_join_denied_wrong_version"

						log(string.format("%s deny %s (cap=%d, reason=%s, rpc=%s)", tag, tostring(peer), pcap, ok and deny_reason or "error", rpc_reason))
						pcall(self.network_router.transmit_to, self.network_router, peer, "rpc_on_join_denied", rpc_reason)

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
					local alive = hb_alive()
					local ok, block = pcall(function()
						local used, _max_slot, min_cap = scan(self, peer)
						local eff_cap = alive and min_cap or math.min(min_cap, OLD_MAX)

						if peer ~= my_peer() then
							eff_cap = math.min(eff_cap, peer_cap(peer))
						end

						return used >= eff_cap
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

				local ok, r1, r2, r3 = pcall(orig, self, strat, ...)

				rawset(r, "transmit_to_all", own)

				if not ok then
					error(r1, 0)
				end

				return r1, r2, r3
			end
			sg._hb8_respawn = true
		end

		-- 出发舱自适应：飞船里有 4 个出发舱，底层网络字段 seated_units (unit_array_4) + seat_index (2-bit, 1..4) 原生支持每舱最多 4 人。
		-- 按当前房内人数自适应每舱上限 ceil(人数 / 4)：1～4 人每舱 1 人，5～8 人每舱 2 人，9～12 人每舱 3 人，13 人每舱 4 人；
		-- 同时受房内最低客户端版本保护（含原版限每舱 1 人、含老版 8 人限每舱 2 人；超出安全上限的座位会被请出）。
		local POD_UNIT = "gameobjects/gameobject_hellpod_menu" -- 【源码】lua__generated__unit_path_to_network_object.lua:1074
		local POD_MAX_CAP = 4 -- 底层网络协议最大座位数（unit_array_4 / seat_index 1..4）
		local POD_STALE = 1 -- 秒，规则过期时间（不在飞船 / 未更新则回原版每舱 1 人）
		local POD_KICK_GAP = 1 -- 秒，有低版本玩家时请出超限座位玩家的重发间隔
		local POD_EMPTY = {} -- draw_ui 临时替换 seated_units 用的空表

		G.pod = G.pod or { cap = 1, safe_cap = 1, close_all = false, extra_busy = false, max_seat_busy = 0, t = -math.huge, kick_t = -math.huge }

		-- 设置表可能套了一层保护（loadout_settings.lua:4420 / strat_params.lua:90-104），写的时候写里面那份
		local function read_protected_tbl(tbl)
			return tbl.__protected_table
		end

		local function inner(t)
			if type(t) ~= "table" then
				return t
			end

			if getmetatable(t) == nil then -- 没有元表的普通表（载具等每帧都会问到）：直接取，不建闭包、不 pcall
				local p = rawget(t, "__protected_table")

				return type(p) == "table" and p or t
			end

			local ok, p = pcall(read_protected_tbl, t)

			if ok and type(p) == "table" then
				return p
			end

			return t
		end

		-- 识别出发舱的 seat_info 并幂等补齐到 POD_MAX_CAP（4）个座位（浅拷贝 1 号座位的全部字段，含 can_interact 函数）
		local function pod_seats(list)
			list = inner(list)

			if type(list) ~= "table" then
				return nil
			end

			local first = inner(list[1])

			if type(first) ~= "table" or first.name ~= "drop_pod" or first.attach_node ~= "j_character_attach" then
				return nil
			end

			for k = #list + 1, POD_MAX_CAP do
				local copy = {}

				for fk, fv in pairs(first) do
					copy[fk] = fv
				end

				list[k] = copy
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
			if pod_fresh() then
				local c = tonumber(G.pod.cap) or 1

				if c >= 1 and c <= POD_MAX_CAP then
					return c
				end
			end

			return 1
		end

		pod_extra_busy = function(limit)
			if not pod_fresh() then
				return false
			end

			local max_allowed = tonumber(limit) or 1

			return (tonumber(G.pod.max_seat_busy) or 0) > max_allowed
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

			local ok, r1, r2, r3 = pcall(fn, ...)

			for k, v in pairs(saved) do
				map[k] = v
			end

			if not ok then
				error(r1, 0)
			end

			return r1, r2, r3
		end

		local function update_pod_rules(self)
			local _u, _m, min_cap = scan(self)
			local safe_cap = safe_pod_cap_for(min_cap)

			local active = 0

			for _, pl in ipairs(self.players or {}) do
				local go = pl.player_go

				if go ~= nil and go:exists() then
					active = active + 1
				end
			end

			-- 自适应每舱人数：1～4 人每舱 1 人，5～8 人每舱 2 人，9～12 人每舱 3 人，13+ 人每舱 4 人，不超过安全上限
			-- 关闭 HellBox 且人数 <= 4 时按原版每舱 1 人
			if not hb_alive() and active <= OLD_MAX then
				safe_cap = 1
			end

			local want_cap = math.max(1, math.min(POD_MAX_CAP, math.ceil(math.max(1, active) / OLD_MAX)))

			G.pod.safe_cap = safe_cap
			G.pod.cap = math.min(safe_cap, want_cap)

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
			local max_seat_busy = 0
			local em = self.entity_manager

			if type(em) == "table" and type(em.get_master_entities) == "function" then
				local ok, pods = pcall(em.get_master_entities, em, "drop_pod")

				if ok and type(pods) == "table" then
					local kicked = 0
					local can_kick = safe_cap < POD_MAX_CAP and (now - G.pod.kick_t >= POD_KICK_GAP)

					for pod_unit in pairs(pods) do
						if EntityAux.has_component_master(pod_unit, "seat") then
							local seat = EntityAux.state_master(pod_unit, "seat")
							local su = type(seat) == "table" and seat.seated_units

							if type(su) == "table" then
								for k = 1, POD_MAX_CAP do
									local u = su[k]

									if u ~= nil and Unit.alive(u) then
										if k > max_seat_busy then
											max_seat_busy = k
										end

										if k > safe_cap and can_kick and self.network_router then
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
						log("pod safe_cap=" .. safe_cap .. ": asked " .. kicked .. " player(s) in extra pod seats to exit")
					end
				end
			end

			G.pod.max_seat_busy = max_seat_busy
			G.pod.extra_busy = max_seat_busy > 1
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

		-- 舱什么时候关：照原版 lua__components__drop_pod_component.lua:26-65，只在多人规则（每舱 > 1 人）生效时把「有人就关」改成
		-- 「满员（n >= cap）或全员进舱 / 进入简报后（G.pod.close_all）才关」，空舱保持开着
		local function wrap_drop_pod(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_pod") or type(cls.update_masters) ~= "function" then
				return
			end

			local orig = cls.update_masters

			cls.update_masters = function(self, entities, dt, ...)
				local cur_cap = pod_cap()

				if cur_cap <= 1 then
					return orig(self, entities, dt, ...)
				end

				for unit, ctx in pairs(entities) do
					local state = ctx.state
					local info = ctx.settings.drop_pod_info

					if not state.is_dropped and not state.is_disabled then
						local seat = EntityAux.state_master(unit, "seat")
						local seats = type(seat) == "table" and pod_seats(seat.seat_info)
						local cap = seats and math.min(cur_cap, #seats) or 1
						local n = 0

						for k = 1, POD_MAX_CAP do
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

					local ok, r1, r2, r3 = pcall(orig_draw, self, data, ...)

					st.seat_info, st.seated_units = old_info, old_units

					if not ok then
						error(r1, 0)
					end

					return r1, r2, r3
				end
				cls._hb8_pod_draw = true
			end
		end

		-- 默认多人 HUD（合自 3374a08d，适配 13 人上限与 16 格 4×4 板型，同时保留 V1.18 本机玩家名字栏高亮）：
		--   1) 16 格板型（4×4，每排 4 个往上叠）：第 1 排与原版完全同位（y=54），向上每排间隔 36（容得下头顶 30 高冷却战备）。
		--   2) 始终把本机玩家排在最前面（单本机时永远在左下第 1 格），其余在线队友紧跟在后，适配无 MOD 原版 4 人房（本机坐 2～4 号位也排第 1 格）。
		--   3) 任务里平时只显示本机面板、隐藏其他队友；按 Tab 时地图透明居中显示（面板保持 normal 高度不展开，不顶起上排），同时展开全部队友的完整 HUD。
		--      飞船大厅与录像回放时显示全部玩家面板。
		local HUD_COLS = 4
		local HUD_MAX_SLOTS = 16 -- 4×4 板型，预留到 16 格（目前上限 13）
		local HUD_ROW_GAP = 36 -- 面板本体 76 + 净间距 36 = 112 排距（容得下头顶 30 高冷却战备与 25 高背包框）
		local DESIGN_W = 1280 -- 【源码】lua__gui__hd_gui.lua:16-19（design_resolution.width）
		local DESIGN_H = 720 -- 【源码】lua__gui__hd_gui.lua:16-19（design_resolution.height）
		local PANEL_DEFAULT_W = 248 -- 【源码】lua__settings__hud_settings_default.lua:17（players.default.width）
		local DEAD_RIGHT_MARGIN = 64 -- 死亡队友右上角排列距右边距（设计像素）
		local DEAD_TOP_MARGIN = 48 -- 死亡队友右上角排列距顶边距（设计像素）
		local DEAD_GAP = 8 -- 死亡队友右上角排列纵向间距
		local DEAD_MIN_Y = 160 -- 死亡队友纵列触底后向左换新列的下限 Y
		local MAP_CENTER_X = 640 -- 透明中置地图中心 X（1280 正中）
		local MAP_CENTER_Y = 440 -- 透明中置地图中心 Y
		local MAP_SIZE = 320 -- 透明中置地图边长（设计像素）
		local MAP_BG_ALPHA = 70 -- 地图半透明暗底不透明度（0..255，约 27%）
		local MAP_BORDER_ALPHA = 95 -- 地图半透明细边框不透明度（0..255）
		local MAP_TERRAIN_ALPHA = 0.42 -- 地图地形层透明度比例
		local MAP_GRID_ALPHA = 0.40 -- 地图网格线透明度比例
		local VANILLA_NAME_A = 255 -- 【源码】lua__hud__hud.lua:2011（draw_rank_and_title 写死的浅灰名字色 alpha）
		local VANILLA_NAME_RGB = 178 -- 【源码】lua__hud__hud.lua:2011（draw_rank_and_title 写死的浅灰名字色 R/G/B）
		local SELF_NAME_COLOR = { 255, 255, 255, 255 } -- 本机玩家名字字色（纯白）
		local SELF_NAME_BAR_COLOR = { 200, 80, 80, 80 } -- 本机玩家名字条底色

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

		local function is_replay_active()
			local np = rawget(_G, "HellBoxNetPlayState")

			return type(np) == "table" and np.active == true
		end

		-- 「联机 → 状态栏」多人地图置中开关（hop.txt 的 center_map，默认开启；关闭后恢复原版面板内展开地图）
		local function is_center_map_on()
			local hop = rawget(_G, "HellBoxHop")
			local cfg = type(hop) == "table" and hop.config

			if type(cfg) ~= "table" then
				return true
			end

			local v = cfg.center_map

			if v == nil then
				return true
			end

			return v ~= "0"
		end

		-- 「联机 → 状态栏」多人置中地图 HUD 不透明度（hop.txt 的 center_map_opacity，10..100，默认 40%）
		local function center_map_alpha_ratio()
			local hop = rawget(_G, "HellBoxHop")
			local cfg = type(hop) == "table" and hop.config
			local raw = type(cfg) == "table" and tonumber(cfg.center_map_opacity) or nil

			if not raw or raw ~= raw then
				return 0.40
			end

			if raw < 10 then
				raw = 10
			elseif raw > 100 then
				raw = 100
			end

			return raw / 100.0
		end

		-- 「显示」页「简化 HUD」开关（hop.txt 的 simple_hud，默认关闭 = 常驻显示所有人完整 HUD；开启 = 平时隐藏存活队友，按 Tab 展开）
		local function is_simple_hud()
			local hop = rawget(_G, "HellBoxHop")
			local cfg = type(hop) == "table" and hop.config

			return type(cfg) == "table" and cfg.simple_hud == "1"
		end

		local function panel_width(self, j)
			local info = self.hud_info and self.hud_info[j]

			return info and info.width or PANEL_DEFAULT_W
		end

		local function is_local_player(player)
			local go = type(player) == "table" and player.player_go

			if not go or type(go.owned) ~= "function" then
				return false
			end

			local ok, own = pcall(go.owned, go)

			return ok and own == true
		end

		local function player_hud_state_is_map(self, idx, p)
			local info = self.hud_info and self.hud_info[idx]
			local cc = rawget(_G, "CharacterComponent")
			local go = type(p) == "table" and p.player_go

			if type(cc) == "table" and type(cc.get_hud_state) == "function" and go and go:exists() and go:has("avatar_unit") then
				local unit = go:get("avatar_unit")

				if unit ~= nil then
					local u = rawget(_G, "Unit")
					local alive = true

					if type(u) == "table" and type(u.alive) == "function" then
						local ok_a, a = pcall(u.alive, unit)

						alive = ok_a and a
					end

					if alive then
						local ok_s, st = pcall(cc.get_hud_state, unit)

						if ok_s and type(st) == "string" then
							return st == "map"
						end
					end
				end
			end

			return info ~= nil and info.state == "map"
		end

		-- 计算视觉槽位（1..16）：本机玩家永远最前（自己始终在第 1 格），其次其他在线队友，最后空位
		local function compute_slots(self, players)
			local list = players or self.players

			if type(list) ~= "table" then
				return nil, nil, 0
			end

			local own, remote, empty = {}, {}, {}

			for idx, pl in ipairs(list) do
				local go = type(pl) == "table" and pl.player_go

				if go and go:exists() then
					if go:owned() then
						own[#own + 1] = idx
					else
						remote[#remote + 1] = idx
					end
				else
					empty[#empty + 1] = idx
				end
			end

			local slots, own_rank = {}, {}
			local s = 0

			for k, idx in ipairs(own) do
				s = s + 1
				slots[idx] = s
				own_rank[idx] = k
			end

			for _, idx in ipairs(remote) do
				s = s + 1
				slots[idx] = s
			end

			for _, idx in ipairs(empty) do
				s = s + 1
				slots[idx] = s
			end

			return slots, own_rank, #own
		end

		local function visual_slot(self, i)
			local slots = self._hb8_slots

			if type(slots) ~= "table" or slots[i] == nil then
				slots = compute_slots(self)
			end

			local slot = type(slots) == "table" and slots[i] or i

			if slot < 1 then
				slot = 1
			elseif slot > HUD_MAX_SLOTS then
				slot = HUD_MAX_SLOTS
			end

			return slot
		end

		-- 按 4×4（16 格板型）计算视觉第 slot 格左下角在设计分辨率（1280×720）里的坐标
		local function slot_design_pos(self, slot)
			local s = HudSettings.settings.player_hud
			local m = Vector3Aux.unbox(self.state_name == "menu" and s.margin_menu or s.margin)
			local hh = s.hud_heights
			local row = math.floor((slot - 1) / HUD_COLS)
			local col = (slot - 1) % HUD_COLS
			local x = m.x + col * (PANEL_DEFAULT_W + s.spacing)
			local y = m.y + row * (hh.normal + HUD_ROW_GAP)

			return Vector3(x, y, 0)
		end

		-- 判断远端队友在任务中是否处于死亡/待复活状态（供右上角排列使用）
		local function go_has_extracted(go_obj)
			return go_obj:has("has_extracted") and go_obj:get("has_extracted")
		end
		local function go_avatar_unit(go_obj)
			return go_obj:has("avatar_unit") and go_obj:get("avatar_unit")
		end
		local function unit_health_st(ea_tbl, u_obj)
			return ea_tbl.has_component(u_obj, "health") and ea_tbl.state(u_obj, "health")
		end

		local function is_player_dead_or_respawning(self, idx, pl)
			local go = type(pl) == "table" and pl.player_go

			if not go or not go:exists() then
				return false, false
			end

			local ok_ex, extracted = pcall(go_has_extracted, go)

			if ok_ex and extracted then
				return false, false
			end

			local info = self.hud_info and self.hud_info[idx]
			local is_countdown = (info and (info.respawn_countdown ~= nil or info.state == "countdown"))
				or (not pl.is_first_spawn and type(pl.spawn_timer) == "number" and pl.spawn_timer > 0)

			if is_countdown then
				return true, true
			end

			local ok_u, unit = pcall(go_avatar_unit, go)
			local u = rawget(_G, "Unit")

			if ok_u and unit and type(u) == "table" and type(u.alive) == "function" then
				local ok_a, alive = pcall(u.alive, unit)

				if ok_a and alive then
					local ea = rawget(_G, "EntityAux")

					if type(ea) == "table" and type(ea.has_component) == "function" and type(ea.state) == "function" then
						local ok_h, hst = pcall(unit_health_st, ea, unit)

						if ok_h and type(hst) == "table" and hst.is_dead then
							return true, false
						end
					end

					if info and info.state == "dead" then
						return true, false
					end

					return false, false
				end
			end

			-- 单位已消失且非首次降落：视为死亡
			if not pl.is_first_spawn and (not info or info.state ~= "wait_for_spawn") then
				return true, false
			end

			return false, false
		end

		-- 任务中未按 Tab 时，将所有死亡/复活倒计时的队友按死亡顺序在右上角从上往下排列
		local function compute_dead_positions(self, players)
			if self.state_name == "menu" or is_replay_active() or type(players) ~= "table" then
				self._hb8_dead_at = nil

				return nil
			end

			local dead_at = self._hb8_dead_at or {}

			self._hb8_dead_at = dead_at

			local now = Application.time_since_launch()
			local dead_list = {}

			for idx, pl in ipairs(players) do
				local go = type(pl) == "table" and pl.player_go

				if go and go:exists() and not go:owned() then
					local dead, is_cd = is_player_dead_or_respawning(self, idx, pl)

					if dead then
						if not dead_at[idx] then
							dead_at[idx] = now + idx * 0.0001
						end

						dead_list[#dead_list + 1] = {
							idx = idx,
							t = dead_at[idx],
							countdown = is_cd,
						}
					else
						dead_at[idx] = nil
					end
				else
					dead_at[idx] = nil
				end
			end

			if #dead_list == 0 then
				return nil
			end

			table.sort(dead_list, function(a, b)
				return a.t < b.t
			end)

			local hh = HudSettings.settings.player_hud.hud_heights
			local base_x = DESIGN_W - DEAD_RIGHT_MARGIN - PANEL_DEFAULT_W
			local top_y = DESIGN_H - DEAD_TOP_MARGIN
			local col = 0
			local cur_y = top_y
			local pos_map = {}

			for _, item in ipairs(dead_list) do
				local panel_h = item.countdown and hh.normal or hh.minimized

				if cur_y - panel_h < DEAD_MIN_Y then
					col = col + 1
					cur_y = top_y
				end

				local y = cur_y - panel_h
				local x = base_x - col * (PANEL_DEFAULT_W + 16)

				-- 存纯坐标表而不是共享 Vector3，防止原版 Hud.get_kia_target_position 原地修改返回的 Vector3 导致卡片偏移到屏幕右边缘
				pos_map[item.idx] = {
					x = x,
					y = y,
					countdown = item.countdown == true,
				}
				cur_y = y - DEAD_GAP
			end

			return pos_map
		end

		local function any_local_map(self)
			if self._hb8_frame_scanned then
				return self._hb8_any_map == true
			end

			if type(self.players) == "table" then
				for idx, pl in ipairs(self.players) do
					local go = type(pl) == "table" and pl.player_go

					if go and go:exists() and go:owned() and player_hud_state_is_map(self, idx, pl) then
						return true
					end
				end
			end

			for _, open in pairs(self._hb8_map or {}) do
				if open then
					return true
				end
			end

			return false
		end

		local function design_pos(self, i)
			if is_simple_hud() and not any_local_map(self) and type(self._hb8_dead_pos) == "table" then
				local dp = self._hb8_dead_pos[i]

				if dp then
					return Vector3(dp.x, dp.y, 0)
				end
			end

			return slot_design_pos(self, visual_slot(self, i))
		end

		-- 默认（不简化）时任务中常驻显示所有队友完整 HUD；开启「简化 HUD」后平时只显示本机 + 右上角阵亡队友、按 Tab 展开全部
		local function hide_panel(self, p, i)
			if not is_simple_hud() or self.state_name == "menu" or is_replay_active() then
				return false
			end

			local go = type(p) == "table" and p.player_go

			if not go or go:owned() then
				return false
			end

			if any_local_map(self) then
				return false
			end

			if type(self._hb8_dead_pos) == "table" and self._hb8_dead_pos[i] ~= nil then
				return false
			end

			return true
		end

		-- 透明中置地图：挂载 custom_map（minimize_huds=false → 面板保持 normal 高度 76 不展开，不顶起上排）
		local function map_center_for(self, i)
			local rank = type(self._hb8_own_rank) == "table" and self._hb8_own_rank[i] or 1
			local total = type(self._hb8_own_total) == "number" and self._hb8_own_total or 1
			local cx = MAP_CENTER_X

			if total > 1 then
				cx = MAP_CENTER_X + (rank - (total + 1) * 0.5) * (MAP_SIZE + 24)
			end

			return cx, MAP_CENTER_Y
		end

		local function ensure_center_map(self, info, i)
			if info.custom_map and not info.custom_map._hb8_center then
				return false
			end

			local cx, cy = map_center_for(self, i)

			if not info.custom_map then
				info.custom_map = {
					_hb8_center = true,
					position = Vector3Aux.box({}, Vector3(cx, cy, 0)),
					size = { MAP_SIZE, MAP_SIZE },
					minimize_huds = false,
					default_zoom = 1
				}
			else
				Vector3Aux.box(info.custom_map.position, Vector3(cx, cy, 0))
				info.custom_map.size[1] = MAP_SIZE
				info.custom_map.size[2] = MAP_SIZE
				info.custom_map.minimize_huds = false
			end

			return true, cx, cy
		end

		-- 绘制透明中置地图期间临时给 map_hd_gui 叠加透明度，并修正中心准星坐标（跑完立即还原）
		-- 注意：Bitsquid 引擎里全局 Color 是带 __call 的 table/userdata，type(Color) 并不是 "function"，不能用 type(mk_color) == "function" 判断！
		local function call_with_transparent_map(map_gui, info, cx, cy, fn, ...)
			if type(map_gui) ~= "table" or type(map_gui.image) ~= "function" or type(map_gui.rotated_image) ~= "function" then
				return fn(...)
			end

			local own_img = rawget(map_gui, "image")
			local own_rot = rawget(map_gui, "rotated_image")
			local orig_img = map_gui.image
			local orig_rot = map_gui.rotated_image
			local mk_color = rawget(_G, "Color")
			local has_color = mk_color ~= nil
			local map_ratio = center_map_alpha_ratio()
			local bg_alpha = math.min(255, math.floor(175 * map_ratio + 0.5))
			local bd_alpha = math.min(255, math.floor(235 * map_ratio + 0.5))
			local terrain_alpha = map_ratio
			local grid_alpha = map_ratio

			map_gui.image = function(g, mat, pos, size, color, ...)
				if mat == "map_background_01" then
					local fade = info.fade or 1

					if has_color and type(g.rect) == "function" and pos and size then
						-- 用 Gui.rect 替代原版厚重底图，确保真正半透明不挡视野，再描 1px 细边框方便辨认范围
						local bg_a = math.floor(bg_alpha * fade)
						local bd_a = math.floor(bd_alpha * fade)
						local z = pos.z or 1

						g:rect(pos, size, mk_color(bg_a, 10, 16, 22))
						g:rect(Vector3(pos.x, pos.y, z + 0.1), Vector2(size.x, 1), mk_color(bd_a, 180, 210, 220))
						g:rect(Vector3(pos.x, pos.y + size.y - 1, z + 0.1), Vector2(size.x, 1), mk_color(bd_a, 180, 210, 220))
						g:rect(Vector3(pos.x, pos.y, z + 0.1), Vector2(1, size.y), mk_color(bd_a, 180, 210, 220))
						g:rect(Vector3(pos.x + size.x - 1, pos.y, z + 0.1), Vector2(1, size.y), mk_color(bd_a, 180, 210, 220))

						return
					elseif has_color then
						color = mk_color(math.floor(bg_alpha * fade), 16, 22, 26)
					end
				elseif mat == "icon_map_dropzone_selection_01" then
					pos = Vector3(cx - 16, cy - 16, 20)
				elseif mat == "hud_map_dottedlines_01" then
					if has_color then
						color = mk_color(math.floor(150 * (info.fade or 1) * grid_alpha), 255, 255, 255)
					end
				end

				return orig_img(g, mat, pos, size, color, ...)
			end

			map_gui.rotated_image = function(g, mat, pos, size, angle, color, ...)
				if (mat == "map" or mat == "custom_map") and has_color then
					color = mk_color(math.floor(255 * (info.fade or 1) * terrain_alpha), 255, 255, 255)
				end

				return orig_rot(g, mat, pos, size, angle, color, ...)
			end

			local ok, r1, r2, r3 = pcall(fn, ...)

			rawset(map_gui, "image", own_img)
			rawset(map_gui, "rotated_image", own_rot)

			if not ok then
				error(r1, 0)
			end

			return r1, r2, r3
		end

		G.compute_slots = compute_slots
		G.slot_design_pos = slot_design_pos
		G.HUD_COLS = HUD_COLS
		G.HUD_MAX_SLOTS = HUD_MAX_SLOTS
		G.HUD_ROW_GAP = HUD_ROW_GAP
		G.MAP_CENTER_X = MAP_CENTER_X
		G.MAP_CENTER_Y = MAP_CENTER_Y
		G.MAP_SIZE = MAP_SIZE

		local function wrap_hud(h)
			if type(h) ~= "table" or rawget(h, "_hb8_pos") or type(h.get_player_hud_pos) ~= "function" then
				return
			end

			-- 每帧开头扫描一次视觉槽位与本机开图状态：按 Tab 同帧展开/收起，零帧延迟
			if type(h.update) == "function" and not rawget(h, "_hb8_upd") then
				local orig_upd = h.update
				local function finish_upd(self, ...)
					self._hb8_frame_scanned = false
					return ...
				end

				h.update = function(self, dt, players, ...)
					local ok, slots, own_rank, own_total = pcall(compute_slots, self, players)

					if ok and type(slots) == "table" then
						self._hb8_slots = slots
						self._hb8_own_rank = own_rank
						self._hb8_own_total = own_total
					end

					local open = false

					if type(players) == "table" then
						for idx, pl in ipairs(players) do
							local go = type(pl) == "table" and pl.player_go

							if go and go:exists() and go:owned() and player_hud_state_is_map(self, idx, pl) then
								open = true

								break
							end
						end
					end

					self._hb8_any_map = open
					self._hb8_frame_scanned = true

					if is_simple_hud() and not open then
						local ok_d, dpos = pcall(compute_dead_positions, self, players)

						self._hb8_dead_pos = ok_d and dpos or nil
					else
						self._hb8_dead_pos = nil
					end

					return finish_upd(self, orig_upd(self, dt, players, ...))
				end
				h._hb8_upd = true
			end

			local orig = h.get_player_hud_pos

			h.get_player_hud_pos = function(self, i, ...)
				if type(i) ~= "number" then
					return orig(self, i, ...)
				end

				return design_pos(self, i)
			end
			h._hb8_pos = true

			-- 修复按 Tab 透明中置地图后枪械/背包错位到左下角 (0, 0)：
			-- 原版 Hud.draw_map 末尾会调 self.hd_gui:move(const_vector_zero)，导致紧随其后（minimize_huds=false）
			-- 的 draw_inventory 以 (0, 0) 为原点画在屏幕左下角；此处在 draw_map 返回后立即恢复 player_hud_pos。
			if type(h.draw_map) == "function" and not rawget(h, "_hb8_draw_map") then
				local orig_map = h.draw_map

				h.draw_map = function(self, dt, unit, info, map_gui, i, ...)
					local r1, r2 = orig_map(self, dt, unit, info, map_gui, i, ...)

					if type(info) == "table" and info.custom_map and not info.custom_map.minimize_huds
							and info.player_hud_pos and self.hd_gui and type(self.hd_gui.move) == "function" then
						self.hd_gui:move(Vector3Aux.unbox(info.player_hud_pos))
					end

					return r1, r2
				end
				h._hb8_draw_map = true
			end

			-- 面板本体：始终本机排第 1 格；平时隐藏存活队友、死亡队友右上角排列、按 Tab 显示全部；本机地图透明中置且面板不展开
			if type(h.draw_hud) == "function" then
				local orig_draw = h.draw_hud

				h.draw_hud = function(self, dt, unit, vp, i, pos, health, inv, char, p, ...)
					local info = type(i) == "number" and self.hud_info and self.hud_info[i]

					if not info then
						return orig_draw(self, dt, unit, vp, i, pos, health, inv, char, p, ...)
					end

					if hide_panel(self, p, i) then
						if not info._hb8_hidden then
							info._hb8_hidden = true
							info.player_hud_pos = nil
							info._hb8_x, info._hb8_y = nil, nil
							self:destroy_gui_objects(info)
							info.previous_state = nil
							info.last_state = nil
						end

						return
					end

					local was_hidden = info._hb8_hidden == true

					info._hb8_hidden = nil

					-- 简化 HUD 模式下，原本隐藏的存活队友阵亡后直接出现在右上角：初始高度直接对齐 minimized，避免从 76 骤缩到 32 时图标跟着晃动
					if was_hidden and is_simple_hud() and not any_local_map(self) and type(self._hb8_dead_pos) == "table" then
						local dp = self._hb8_dead_pos[i]

						if dp and not dp.countdown and HudSettings and HudSettings.settings and HudSettings.settings.player_hud then
							local hh = HudSettings.settings.player_hud.hud_heights

							if hh and hh.minimized then
								info.current_height = hh.minimized
								info.target_height = hh.minimized
							end
						end
					end

					local want = design_pos(self, i)

					if info._hb8_x ~= want.x or info._hb8_y ~= want.y then
						info.player_hud_pos = nil

						if info._hb8_x ~= nil then
							self:destroy_gui_objects(info)
							info.previous_state = nil
							info.last_state = nil
						end

						info._hb8_x, info._hb8_y = want.x, want.y
					end

					local go = type(p) == "table" and p.player_go
					local is_own = go ~= nil and go:owned()
					local own_center, cx, cy = false, MAP_CENTER_X, MAP_CENTER_Y

					if is_own and self.state_name ~= "menu" and is_center_map_on() then
						own_center, cx, cy = ensure_center_map(self, info, i)

						if own_center then
							info.clip_region_set = false

							if info.state == "map" or player_hud_state_is_map(self, i, p) then
								info.fade = 1
							end
						end
					elseif info.custom_map and info.custom_map._hb8_center then
						info.custom_map = nil
						info.clip_region_set = false
					end

					local maps = self.map_hd_gui and self.map_hd_gui[i]

					if own_center then
						call_with_transparent_map(maps, info, cx, cy, orig_draw, self, dt, unit, vp, i, pos, health, inv, char, p, ...)
					else
						orig_draw(self, dt, unit, vp, i, pos, health, inv, char, p, ...)
					end

					self._hb8_map = self._hb8_map or {}
					self._hb8_map[i] = (is_own and info.state == "map") or nil
				end
			end

			-- 本机玩家名字栏高亮（保留 V1.18 体验：本机玩家名字纯白、底色调亮）
			if type(h.draw_rank_and_title) == "function" then
				local orig_rank = h.draw_rank_and_title
				local function finish_rank(old_color, prev_fn, nb, old_bar_color, ...)
					Color = old_color
					orig_color_fn = prev_fn
					if type(nb) == "table" then
						nb.color = old_bar_color
					end
					return ...
				end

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

					return finish_rank(old_color, prev_fn, nb, old_bar_color, orig_rank(self, info, width, height, player, name, unit, health, force, color_slot, ...))
				end
			end

			-- 空位上的「按 A 加入」：按视觉槽位临时换 margin，落在对应 4×4 格内
			if type(h.pre_update_and_draw_hud) ~= "function" then
				return
			end

			local orig_pre = h.pre_update_and_draw_hud
			local pre_margin_box = {}
			local function finish_pre(s, old_m, old_mm, ...)
				s.margin, s.margin_menu = old_m, old_mm
				return ...
			end

			h.pre_update_and_draw_hud = function(self, dt, pads, vp, i, p, ...)
				if type(i) ~= "number" or type(p) ~= "table" or not p.player_go or p.player_go:exists() then
					return orig_pre(self, dt, pads, vp, i, p, ...)
				end

				if self._hb8_map then
					self._hb8_map[i] = nil
				end

				local s = HudSettings.settings.player_hud
				local old_m, old_mm = s.margin, s.margin_menu
				local pos = design_pos(self, i)
				if pos then
					local x = pos.x - (panel_width(self, i) + s.spacing) * (i - 1)
					local m = Vector3Aux.box(pre_margin_box, Vector3(x, pos.y, 0))
					s.margin, s.margin_menu = m, m
				end

				return finish_pre(s, old_m, old_mm, orig_pre(self, dt, pads, vp, i, p, ...))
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

			for k = 1, #COLORS do
				if cols[OLD_MAX + k] == nil then
					local c = COLORS[k]

					cols[OLD_MAX + k] = QuaternionAux.box_elements({}, c[1], c[2], c[3], c[4])
				end

				if names[OLD_MAX + k] == nil and NAMES[k] ~= nil then
					names[OLD_MAX + k] = NAMES[k]
				end
			end

			gs._hb8 = true
		end

		-- 房间列表：新版 13 人房显示「n/13」，老版 8 人房显示「n/8」，原版房显示「n/4」。
		--   房主在房间数据末尾依次写 hb8=1、hb8p=所有>=8p玩家末6位、hb13=1、hb13p=所有>=13p玩家末6位；
		--   原版只认前 21 格，老版 8 人认到 hb8 / hb8p，新版认到 hb13 / hb13p，三代版本互不干扰。
		local function room_max(room)
			if not app_alive() then
				return OLD_MAX
			end

			return type(room) == "table" and (room._hb8_cap or room["#MAX_PLAYERS"]) or OLD_MAX
		end

		local function append_room_field(tbl, key)
			if type(tbl) == "table" and tbl[key] == nil then
				local n = #tbl

				tbl[n + 1] = key
				tbl[key] = n + 1
			end
		end

		local function extend_rooms(gs)
			if type(gs) ~= "table" or rawget(gs, "_hb8_rooms") then
				return
			end

			local rv, filters = gs.room_data_values, gs.multiplayer_filters

			if type(rv) ~= "table" or type(filters) ~= "table" then
				return
			end

			append_room_field(rv, "hb8")
			append_room_field(rv, "hb8p")
			append_room_field(rv, "hb13")
			append_room_field(rv, "hb13p")

			-- 好友列表读 Steam 好友状态（friends_data_values）：补 hb8 和 hb13，兼容老版 8 人和新版 13 人好友视角
			local fv = gs.friends_data_values

			append_room_field(fv, "hb8")
			append_room_field(fv, "hb13")

			for _, f in ipairs(filters) do
				if f.name == "filter_hide_full_games" then
					f.filter_func = function(room, on)
						return on and type(room) == "table" and (room.num_players or 0) >= room_max(room)
					end
				end
			end

			gs._hb8_rooms = true
		end

		-- 房主迁移名单：分别把 >=8p 玩家写入 hb8p，把 >=13p 玩家写入 hb13p，房里所有人收到房间数据变化时记下来，
		-- 以后谁接手当房主都能精确分辨 13 人版 / 老版 8 人版 / 原版，不会错放越界槽位导致闪退。
		local function lobby_members(lobby)
			local ok, members = pcall(lobby.members, lobby)

			return ok and type(members) == "table" and members or {}
		end

		local function modded_tails(lobby, min_cap)
			local req = tonumber(min_cap) or V8_MAX
			local me = my_peer()
			local list = {}

			for _, p in ipairs(lobby_members(lobby)) do
				if p == me or peer_cap(p) >= req then
					list[#list + 1] = peer_tail(p)
				end
			end

			table.sort(list)

			return table.concat(list, ",")
		end

		local function learn_tails(str, lobby, cap_level)
			if type(str) ~= "string" or type(lobby) ~= "table" then
				return 0
			end

			local cap = tonumber(cap_level) or V8_MAX
			local want, n = {}, 0

			for tl in str:gmatch("[^,%s]+") do
				want[tl] = true

				if #tl == PEER_TAIL then
					if cap >= MAX then
						if not G.tails13[tl] then
							G.tails13[tl] = true
							n = n + 1
						end
						G.tails[tl] = true
					else
						if not G.tails[tl] then
							G.tails[tl] = true
							n = n + 1
						end
					end
				end
			end

			for _, p in ipairs(lobby_members(lobby)) do
				if want[peer_tail(p)] and G.peers[p] ~= false then
					local cur = G.peer_cap[p]

					if cur == nil or cur < cap then
						G.peer_cap[p] = cap
					end

					if G.peers[p] == nil then
						G.peers[p] = true
					end
				end
			end

			return n
		end

		G.modded_tails, G.learn_tails = modded_tails, learn_tails

		-- 收到房主发来的房间数据（rpc_on_lobby_data_changed，四个状态各有一个）：记下 hb8p 和 hb13p
		local function learn_room_string(str)
			local ng, gs = rawget(_G, "NetworkGlobal"), rawget(_G, "GameSettings")

			if type(str) ~= "string" or type(ng) ~= "table" or type(ng.data_string_to_table) ~= "function" or type(gs) ~= "table" then
				return
			end

			local data = ng.data_string_to_table(str, gs.room_data_values)
			local n8 = learn_tails(data.hb8p, ng.lobby, V8_MAX)
			local n13 = learn_tails(data.hb13p, ng.lobby, MAX)

			if n8 + n13 > 0 then
				log("learned " .. (n8 + n13) .. " mp peers from room data")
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

		-- 自己当房主：HellBox 开着时在房间数据写上 hb8=1、hb8p、hb13=1、hb13p（每 0.5 秒看一次；换房、房主迁移后也会补上）；
		-- HellBox 关着时清空这四项，对外表现和原版 4 人房间一致。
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
			local alive = hb_alive()

			if not alive then
				for _, k in ipairs({ "hb8", "hb8p", "hb13", "hb13p" }) do
					local idx = lobby.data_table[k]

					if idx ~= nil and lobby.data[idx] ~= nil and lobby.data[idx] ~= " " and lobby.data[idx] ~= "" then
						lobby:set_data(k, " ")
						changed = true
					end
				end

				if changed then
					pcall(lobby.update_room_values, lobby)
				end

				return
			end

			if lobby.data[slot] ~= "1" then
				lobby:set_data("hb8", "1")
				changed = true
			end

			local pslot = lobby.data_table.hb8p

			if pslot ~= nil then
				local list = modded_tails(lobby, V8_MAX)

				if list == "" then
					list = " "
				end

				if lobby.data[pslot] ~= list then
					lobby:set_data("hb8p", list)
					changed = true
				end
			end

			local slot13 = lobby.data_table.hb13

			if slot13 ~= nil and lobby.data[slot13] ~= "1" then
				lobby:set_data("hb13", "1")
				changed = true
			end

			local pslot13 = lobby.data_table.hb13p

			if pslot13 ~= nil then
				local list13 = modded_tails(lobby, MAX)

				if list13 == "" then
					list13 = " "
				end

				if lobby.data[pslot13] ~= list13 then
					lobby:set_data("hb13p", list13)
					changed = true
				end
			end

			if changed then
				-- 马上通知一次「房间数据变了」：房里每个人据此更新 Steam 好友状态、记下名单。不叫的话要等原版 10 分钟一次的刷新
				pcall(lobby.update_room_values, lobby)
			end
		end

		-- 开游戏进主菜单时原版自动建的房间（state_main_menu），Steam 房间上限写死 4 台电脑。
		-- 开了 13 人房间且 HellBox 开着时，建房要 4 台的一律改成 13 台；HellBox 关着时保持原版 4 台。
		local function wrap_create(cls)
			if type(cls) ~= "table" or rawget(cls, "_hb8_create") or type(cls.create) ~= "function" then
				return
			end

			local orig = cls.create

			cls.create = function(self, n, ...)
				if n == OLD_MAX and hb_alive() then
					n = MAX
				end

				return orig(self, n, ...)
			end
			cls._hb8_create = true
		end

		local function room_cap_from_table(t)
			if type(t) ~= "table" then
				return OLD_MAX
			end

			if t.hb13 == "1" then
				return MAX
			end

			if t.hb8 == "1" then
				return V8_MAX
			end

			return OLD_MAX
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
					local cap = ok and room_cap_from_table(t) or OLD_MAX

					room._hb8_cap = cap
					room["#MAX_PLAYERS"] = app_alive() and cap or OLD_MAX
				end

				return room
			end

			-- 好友列表：第 3 个参数是好友状态解开的表，带 hb13 按 13，带 hb8 按 8，没带的按 4（HellBox 关闭时按 4）
			cls.extract_friend_room_info = function(self, name, info, ...)
				local room = f_friend(self, name, info, ...)

				if type(room) == "table" then
					local cap = room_cap_from_table(info)

					room._hb8_cap = cap
					room["#MAX_PLAYERS"] = app_alive() and cap or OLD_MAX
				end

				return room
			end

			-- 画之前补齐：每个房间都要有上限（那条指令直接读它，缺了会显示空）；同时随 HellBox 开关切换 4 / 8 / 13
			cls.draw_rooms_info = function(self, ...)
				local alive = app_alive()

				if type(self.displayable_rooms) == "table" then
					for _, room in ipairs(self.displayable_rooms) do
						if type(room) == "table" then
							local cap = room._hb8_cap or room["#MAX_PLAYERS"] or OLD_MAX

							room._hb8_cap = cap
							room["#MAX_PLAYERS"] = alive and cap or OLD_MAX
						end
					end
				end

				return f_draw(self, ...)
			end

			-- 原版：本机人数 > 4 - 房间人数 就说满了。多人房间临时把人数减去多出的上限（HellBox 关闭时按原版 4 算）
			cls.trigger_join_dialog = function(self, ...)
				pcall(mark_engine_hash)

				local room = type(self.displayable_rooms) == "table" and self.displayable_rooms[self.selected_room]
				local n = type(room) == "table" and room.num_players
				local cap = room_max(room)

				if type(n) ~= "number" or cap == OLD_MAX then
					return f_join(self, ...)
				end

				room.num_players = n - (cap - OLD_MAX)

				local ok, r1, r2, r3 = pcall(f_join, self, ...)

				room.num_players = n

				if not ok then
					error(r1, 0)
				end

				return r1, r2, r3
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

			local compact_card = h < 92
			local name_y = h - bar - (compact_card and 21 or 26)
			local full = h >= CARD_FULL
			local name_color = Color(255, 178, 178, 178)

			if not full and done then
				name_color = Color(255, 150, 230, 150) -- 放不下状态行时，选好了的名字变绿
			end

			local rank_sz = compact_card and 18 or 24

			if rank and rank.icon then
				gui:image(rank.icon, Vector3(4, name_y - 2, layer + 10), Vector2(rank_sz, rank_sz))
			end

			gui:text(name, Vector3(rank_sz + 8, name_y, layer + 10), name_color, nil, size)

			-- 主武器 + 战略配备图标（13 人 + 本机 2P 时卡片较矮，适当缩小图标避免压到底边）
			local icon_sz = compact_card and 28 or 36
			local icon_step = compact_card and 32 or 38
			local pri_w = compact_card and 66 or 82
			local icon_y = name_y - (compact_card and 34 or 46)

			if go:get("using_random_loadout") then
				gui:image("loadout_random", Vector3(8, icon_y, layer + 10), Vector2(icon_sz + 4, icon_sz + 4))
			else
				local wi = go:get("primary_weapon_index") or 0
				local w = wi > 0 and LoadoutSettings.primary_weapon[wi]

				if w and w.icon then
					gui:image(w.icon, Vector3(6, icon_y + 2, layer + 10), Vector2(pri_w, icon_sz))
				end

				local slot = 0

				for id = #LoadoutSettings.static_stratagems + 1, LoadoutSettings.nr_of_stratagem_slots do
					local si = go:get("stratagem" .. tostring(id) .. "_index") or 0
					local s = si > 0 and LoadoutSettings.stratagems[si]

					if s then
						MenuScreenBase:draw_stratagem_icon(nil, gui, s, go:get("stratagem" .. tostring(id) .. "_upgrade") or 0,
							Vector3(pri_w + 14 + slot * icon_step, icon_y + 2, layer + 10), Vector2(icon_sz, icon_sz))
					end

					slot = slot + 1
				end
			end

			-- 开启「更好的战略配备」时，先在底部右侧绘制副武器/手雷/天赋小图标并记录剩余宽度 rx，
			-- 再绘制左侧状态字（必要时自动缩字号），防止状态字与右侧小图标重叠；紧凑 9～13 人卡片空间不足时跳过底栏小图标防撞主图标。
			local rx = CARD_W - 6
			local bl = rawget(_G, "BetterLoadout")
			local ex_h = full and 18 or 14
			local can_draw_mini = full or (not compact_card and icon_y >= ex_h + 6)
			local bl_split = type(bl) == "table" and type(bl.is_active_live) == "function" and bl.is_active_live()
			local bl_any = bl_split
				or (type(bl) == "table" and type(bl.is_balance_live) == "function" and bl.is_balance_live())
				or (type(bl) == "table" and type(bl.has_custom_perks_live) == "function" and bl.has_custom_perks_live())

			if can_draw_mini and bl_any
					and not self.is_proving_ground_trial and not go:get("using_random_loadout")
					and type(bl.get_peer_selection) == "function" then
				local ok_sel, pk_id, s_id, g_id = pcall(bl.get_peer_selection, go)

				if ok_sel then
					local s_def = bl_split and bl.SIDEARM_MAP and bl.SIDEARM_MAP[s_id]
					local g_def = bl_split and bl.GRENADE_MAP and bl.GRENADE_MAP[g_id]
					local ex_y = full and (icon_y - 24) or 3

					local function draw_card_mini_icon(icon_name, max_w, max_h)
						if type(icon_name) ~= "string" then
							return
						end

						local is_wep = icon_name:sub(1, 8) == "wepicon_"
						local rw = is_wep and 180 or 240
						local rh = 60
						local sc = math.min(max_w / rw, max_h / rh)
						local iw = math.max(12, math.floor(rw * sc))
						local ih = math.max(10, math.floor(rh * sc))

						rx = rx - iw

						local iy = ex_y + math.floor((max_h - ih) * 0.5)

						pcall(gui.image, gui, icon_name, Vector3(rx, iy, layer + 10), Vector2(iw, ih))
						rx = rx - 3
					end

					if g_def and g_def.icon then
						draw_card_mini_icon(g_def.icon, full and 36 or 30, ex_h)
					end

					if s_def and s_def.icon then
						draw_card_mini_icon(s_def.icon, full and 40 or 34, ex_h)
					end

					if full and type(pk_id) == "string" and pk_id ~= "" then
						local pk_icon = bl.EXTRA_PERK_MAP and bl.EXTRA_PERK_MAP[pk_id] and bl.EXTRA_PERK_MAP[pk_id].icon

						if not pk_icon and type(bl.get_custom_perks_map) == "function" then
							local cmap = bl.get_custom_perks_map()

							pk_icon = type(cmap) == "table" and cmap[pk_id] and cmap[pk_id].icon or nil
						end

						if not pk_icon and type(LoadoutSettings) == "table" and type(LoadoutSettings.perks) == "table" then
							local p_idx = LoadoutSettings.get_item_id_by_name and LoadoutSettings.get_item_id_by_name("perks", pk_id)

							pk_icon = p_idx and p_idx > 0 and LoadoutSettings.perks[p_idx] and LoadoutSettings.perks[p_idx].icon
						end

						if pk_icon then
							draw_card_mini_icon(pk_icon, 36, ex_h)
						end
					end
				end
			end

			if full then
				local text = LocalizationManager:string(done and "loadout_client_loadout_done" or "loadout_client_loadout_in_progress")
				local st_size = FontSettings.fonts.body.font_size - 2
				local max_st_w = math.max(48, rx - 12)

				while st_size > 8 and max_st_w < gui:get_text_extents(text, nil, st_size, true) do
					st_size = st_size - 1
				end

				gui:text(text, Vector3(8, icon_y - 22, layer + 10), done and Color(255, 150, 230, 150) or Color(255, 178, 178, 178), nil,
					st_size)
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

		-- 结算界面 5～13 人：
		--   1～4 人一律不动（和原版一模一样）。
		--   5～8 人：单排按同一比例缩小进 RESULT_W 宽居中，底边和原版对齐。
		--   9～13 人：自动折成上下两排居中（上排 ceil(n/2) 栏、下排 n - ceil(n/2) 栏），避免单排缩到 0.35 倍看不清数字；
		--             结算面板高 400（state_mission_end.lua:1444），两排限制在 y=44..506 之间，不压顶部任务标题/星级。
		local RESULT_PITCH = 280 -- 原版每栏间距
		local RESULT_PANEL = 248 -- 原版栏宽
		local RESULT_BOTTOM = 92 -- 原版结算底边离下
		local RESULT_W = 1200 -- 整排最多占多宽（设计宽 1280，两边各留 40）
		local RESULT_PANEL_H = 400 -- 【源码】lua__states__state_mission_end.lua:1444（PC 结算面板目标高度）
		local RESULT_2ROW_BOTTOM = 44 -- 9～13 人结算两排时下排底边离下
		local RESULT_2ROW_GAP = 14 -- 9～13 人结算两排之间的竖向空隙
		local RESULT_2ROW_MAX_SCALE = 0.56 -- 2 × 400 × 0.56 + 14 = 462，顶边 44 + 462 = 506，不压顶部标题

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

		-- 第 slot 栏（共 n 栏）：返回 缩放、横向偏移、纵向偏移（都是缩放前的设计坐标）。
		-- col = 原版拿来算位置的栏号，orig_bottom = 原版写死的底边离下；
		-- 可选 opts（9～13 人两排参数）：{ panel_h, bottom2, row_gap, max_scale }
		local function results_place(n, slot, col, user, orig_bottom, opts)
			local u = (type(user) == "number" and user > 0) and user or 1
			local orig_b = type(orig_bottom) == "number" and orig_bottom or RESULT_BOTTOM

			if n <= V8_MAX then
				local k = math.min(1, RESULT_W / ((n - 1) * RESULT_PITCH + RESULT_PANEL))
				local dx = RESULT_PITCH * (slot - col) + RESULT_PITCH / 2 * (OLD_MAX - n)
				local dy = (orig_b - 360 * (1 - k) / u) / k - orig_b

				return k, dx, dy
			end

			local n_top = math.ceil(n / 2)
			local n_bot = n - n_top
			local k = math.min(1, RESULT_W / ((n_top - 1) * RESULT_PITCH + RESULT_PANEL))
			local panel_h = (type(opts) == "table" and opts.panel_h) or RESULT_PANEL_H
			local bot_y = (type(opts) == "table" and opts.bottom2) or RESULT_2ROW_BOTTOM
			local row_gap = (type(opts) == "table" and opts.row_gap) or RESULT_2ROW_GAP
			local max_k = type(opts) == "table" and opts.max_scale

			if type(max_k) == "number" and k > max_k then
				k = max_k
			end

			local is_top = slot <= n_top
			local row_n = is_top and n_top or n_bot
			local row_slot = is_top and slot or (slot - n_top)
			local target_b = is_top and (bot_y + panel_h * k + row_gap) or bot_y
			local dx = RESULT_PITCH * (row_slot - col) + RESULT_PITCH / 2 * (OLD_MAX - row_n)
			local dy = (target_b - 360 * (1 - k) / u) / k - orig_b

			return k, dx, dy
		end

		G.results_place = results_place

		local RESULT_2ROW_OPTS = {
			panel_h = RESULT_PANEL_H,
			bottom2 = RESULT_2ROW_BOTTOM,
			row_gap = RESULT_2ROW_GAP,
			max_scale = RESULT_2ROW_MAX_SCALE
		}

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

				local k, dx, dy = results_place(n, slot, col, gm.ui_scale_user, RESULT_BOTTOM, RESULT_2ROW_OPTS)
				local old_h, old_v = gm.scale_horizontal, gm.scale_vertical

				gm:begin_scale(k, k)
				gm:begin_group(dx, dy)

				local ok, r1, r2, r3 = pcall(orig, self, idx, player, a, b, c, col, ...)

				gm:end_group()
				gm.scale_horizontal, gm.scale_vertical = old_h, old_v

				if not ok then
					error(r1, 0)
				end

				return r1, r2, r3
			end
			cls._hb8_results = true
		end

		-- 原版结算界面会把 mission_stats（含 players = total_players）写入 SaveManager 并上报官方服务器
		-- （lua__states__state_mission_end.lua:872, 972）。超过 4 人时把写进官方上报的 players 封顶为 4，
		-- 防止官方后端异常；不影响 HellBox 本地战绩（hellbox_results.lua）记录真实 13 人数据。
		local function wrap_stats_upload(sm)
			if type(sm) ~= "table" or rawget(sm, "_hb8_stats") or type(sm.set) ~= "function" then
				return
			end

			local orig = sm.set

			sm.set = function(self, key, val, ...)
				if key == "mission_stats" and type(val) == "table" and type(val.players) == "number" and val.players > OLD_MAX then
					local copy = {}

					for k, v in pairs(val) do
						copy[k] = v
					end

					copy.players = OLD_MAX

					return orig(self, key, copy, ...)
				end

				return orig(self, key, val, ...)
			end
			sm._hb8_stats = true
		end

		-- 加载界面 5～13 人：
		-- 原版 StateMissionStart.draw_player_hud（lua__states__state_mission_start.lua:1341-1422）同样按 x = 96 + 280×(col−1) − 640、
		-- "center"/"bottom"、名牌宽 248 摆每一栏，底边离下 54（1343 行）；
		-- 1～4 人不动，5～8 人单排居中，9～13 人两排自适应居中（名牌高约 68，两排总高 < 110px，不挡中间飞船/空投舱画面）。
		-- 回放（netplay.lua，HellBoxNetPlayState.active 为真）由 netplay 自行排版，回放期间这里不动。
		local LOADING_BOTTOM = 54 -- 【源码】lua__states__state_mission_start.lua:1343（原版加载界面名牌底边离下）
		local LOADING_2ROW_OPTS = {
			panel_h = 68, -- minimized(35) + name_bar(24) + color_bar(8) ≈ 67
			bottom2 = LOADING_BOTTOM,
			row_gap = 12
		}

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

				local k, dx, dy = results_place(n, col, col, gm.ui_scale_user, LOADING_BOTTOM, LOADING_2ROW_OPTS)
				local old_h, old_v = gm.scale_horizontal, gm.scale_vertical

				gm:begin_scale(k, k)
				gm:begin_group(dx, dy)

				local ok, r1, r2, r3 = pcall(orig, self, col, info, ...)

				pcall(gm.end_group, gm)
				gm.scale_horizontal, gm.scale_vertical = old_h, old_v

				if not ok then
					error(r1, 0)
				end

				return r1, r2, r3
			end
			cls._hb8_loading = true
		end

		-- 原版 DifficultySettings.difficulty_points_scale 只有 1～4 人（1, 1.5, 1.75, 2），遭遇战按人数取倍数
		-- （encounter_manager 310 行 → difficulty_settings 178 行）；5 人起取到 nil 会算术报错闪退。
		-- 用户确认：按原版规律每多一人 +0.25，补齐第 5～15 人（2.25 ～ 4.75），同时兼容分屏按组人数取倍率。
		local DIFF_SCALE_EXTRA = { 2.25, 2.5, 2.75, 3.0, 3.25, 3.5, 3.75, 4.0, 4.25, 4.5, 4.75 }

		local function extend_difficulty(ds)
			local scale = type(ds) == "table" and rawget(ds, "difficulty_points_scale")

			if type(scale) ~= "table" then
				return
			end

			for k = 1, #DIFF_SCALE_EXTRA do
				if scale[OLD_MAX + k] == nil then
					scale[OLD_MAX + k] = DIFF_SCALE_EXTRA[k]
				end
			end
		end

		local function hook_all()
			-- 防闪退的放最前、各自 pcall：后面哪一步出错也不能让它们挂不上
			pcall(wrap_trophy, rawget(_G, "TrophyManager"))
			pcall(wrap_npc, rawget(_G, "InteractableNpcDialogueComponent"))
			pcall(wrap_results, rawget(_G, "StateMissionEnd"))
			pcall(wrap_stats_upload, rawget(_G, "SaveManager"))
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

		log(MAX .. " players on, hud " .. HUD_COLS .. "x" .. math.floor(HUD_MAX_SLOTS / HUD_COLS) .. (HB_ONLY and ", hellbox only" or ""))
	end
end
