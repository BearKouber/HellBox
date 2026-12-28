-- [room gate] 联机限制（2026-11-23 V1.07，用户定）。由 build.py 追加到 character_state_machine 末尾，要在用到它的脚本前面。
--
-- 带箱子上车、丢支援装备、补给背包自己用、自动定位任务位置、分屏：当客机时只在「有 MOD 的房间」生效，进普通房间不生效。
--   能用：没有房间（单机 / 主菜单）、自己是房主、房主装了 HellBox（房间数据有 hellbox_play 或 hellbox 键）、
--         房主开着分屏（CameraCTRL：任务里房主角色的 camera_target 上有分屏模块的暗号，判断照 peer_modes.lua 的 read）。
--   看到过房主的分屏暗号后，这个房间一直算有 MOD（回飞船时没有暗号也不收回），换房间才重新看。
-- 别的脚本调 HellBoxRoomGate.ok()（每秒最多重算一次）；这个脚本没装时它们当「能用」。
--
-- 2026-12-04（批次 0 房间规则）：
--   1) 客机房间分类（compute / room_kind）细分为四种：
--        hellbox（房主装了 HellBox 且开着）、hellbox_off（房主装了 HellBox 但关着）、
--        camera（房主没装 HellBox 但开着单独版 CameraCTRL）、vanilla（原版房主）；
--        非客机仍为 solo / host（异常为 error）。
--      G.ok() 仅对 solo / host / hellbox / error 返回 true；
--      G.plain_guest()（= not G.ok()）是「当普通房间客机」的唯一入口（hellbox_off / camera / vanilla 都算普通房间）。
--      注：camera_link 跟随单独版 CameraCTRL 走 host_camera_mode()，不经过 ok()，不受影响。
--   2) G.hex_room()：判断本机当房主时是否开了玩法（2026-12-04 批次 0b：仅 play / data / limit 三项，
--      移除了 carry / drop 与真训练场 trial；房里已有普通玩家 G.mixed() 时返回 false, "mixed"），
--      本机 HellBox 关着或出错时返回 false（出错不拦人）。
--   3) 进房拦人：挂在 StateMenu / StateGame / StateMissionStart / StateMissionEnd 的 rpc_on_join_request 上；
--      每次收到进房请求先记 G.join_hb[peer] = is_hb_client(engine_hash)；
--      房主开着 HellBox、不在回放、且 hex_room() 为真时，对 engine_hash 不含 |hb8 / |hb13 / |hbx 的非 HellBox 玩家
--      发 rpc_on_join_denied("network_join_denied_wrong_version")（游戏端显示版本不符提示）并拦下。
--   4) |hbx 标记：8p 没装（HellBox8P.on ~= true）时由本模块在 BUILD_ENGINE_HASH 末尾加/去 |hbx（本机开着加、关着去）。
--   5) 2026-12-04（批次 0b）房里有普通玩家（G.mixed()）与统一入口 G.play_blocked()：
--      - Steam 房间每秒同步成员数据 hb_alive="1"/"0"；
--      - G.mixed() 检查当前 state.players 里已接受的其他人（player_go 非 owned 或 reserved_info.peer_id）是否有非 HellBox 玩家；
--      - G.play_blocked() = G.plain_guest() or G.mixed()，供 custom_modifiers / data_live 等模块统一判断玩法暂停。
--   6) 2026-12-04（批次 0c）整局锁定（用户定）：「一局」= 进关卡（state game）到回飞船（state menu）之间，
--      结算画面（mission_end）和中间的过场（transition）也算在这一局里。
--      - 房主：这一局里只要出现过普通玩家（开局时就在，或中途进来），G.mixed() 一直为真到这一局结束；
--        普通玩家中途走了也不恢复。回飞船后再按房里实际有没有普通玩家判断（飞船上仍是约 1 秒跟着变）。
--        开局时的判断沿用进关卡前最后一次结果（飞船 / 出发时房里有普通玩家 = 这一局按原版）。
--      - 房主每秒把「现在是否按原版」（= G.mixed()：房里有普通玩家或整局锁定）写进房间数据 hb_lock（"1" / "0"），客机记下来，换房主时用。
--      - 换房主（lobby_host 变了；局里、飞船上都看）：
--          新房主是自己：换之前是 HellBox 房间且没锁 → 把房里现有的人都记成「带 HellBox 记号进的房」（join_hb，
--            这个房间里一直有效；局域网没有成员数据，不再 10 秒后当原版）；换之前已经是原版（普通房间或已锁）→ 这一局继续按原版。
--          新房主是别人（只在一局里）：换之前这一局是 HellBox 房间且没锁 → 这一局剩下时间读不到新房主的 HellBox 记号
--            （vanilla / camera）时仍当 HellBox 房间；新房主明确发「HellBox 关着」（hellbox_off）时照常按普通房间。
--        开局时就是普通房间的，这一局照旧按原版，不受影响。
--   7) 2026-12-04（批次 0d，用户定）：
--      - 中途换房主沿用老房主的配置：这一局是 HellBox 房间、没锁时换房主到我，这一局记 round.inherit = true，
--        G.inherit_round() 为真到这一局结束。data_live / hellbox_follow / hellbox_play 在客机时一直留着老房主那份配置
--        （数据、修正参数 / 控件、难度增强、玩法、跟随项），接手后照这份执行并照这份广播（新房主自己就是老房主配置的客机）；
--        回到飞船（或不回飞船直接下一关）再按新房主自己的设置。房主定配装本来就是这一关定下的（host_loadout 的 frozen），不用改。
--      - 普通玩家只看「开局时 / 中途新进来的是不是没装 HellBox」：这一局里确认过开着 HellBox 的人（开局前最后一次在飞船上看到、
--        或这一局里看到过：成员数据 hb_alive=1 或进房带 HellBox 记号），之后心跳断了 / 主动关了（hb_alive=0）这一局也不算普通玩家，
--        不触发整局锁定，回飞船再看（飞船上关照旧马上算）。只靠「刚进来 10 秒内不知道」放行的不算确认过。
--      - 本机 HellBox 在对局中关掉 / 闪退：hellbox_alive.lua 的 on() 这一局照旧为真，这里的拦人、hb_alive、hb_lock 都照开着时的走。
-- 注意：本文件拼进 character_state_machine，严禁顶层 return。
do
	local G = HellBoxRoomGate or {}

	HellBoxRoomGate = G
	G.next_at = G.next_at or -1
	G.last = G.last ~= false
	G.why = G.why or "solo"
	G.join_hb = G.join_hb or {}
	G.peer_first_seen = G.peer_first_seen or {}
	G.mixed_next_at = G.mixed_next_at or -1
	G.mixed_last = G.mixed_last == true
	G.mixed_peers = G.mixed_peers or {}
	G.mixed_live = G.mixed_live == true

	-- 2026-12-04（批次 0b）：「开了玩法」仅看 play / data / limit（带箱子上车、丢支援装备与真训练场不再算）
	local JOIN_STATES = { "StateMenu", "StateGame", "StateMissionStart", "StateMissionEnd" }
	local SIG_HBX = "|hbx"
	local ALIVE_KEY = "hb_alive"
	-- 2026-12-04（批次 0c）：房主写「这一局锁成原版」的房间数据键；这一局里算「还在这一局」的 state
	local LOCK_KEY = "hb_lock"
	local ROUND_KEEP = { game = true, mission_end = true, transition = true }
	-- 2026-12-28 开发者全数据版编译标记：公开发行版为 false，彻底屏蔽「关闭无 MOD 玩家进房检测」
	local DEV_BUILD = "@HELLBOX_DEV_BUILD@" == "1"

	local function now()
		local app = rawget(_G, "Application")

		if type(app) == "table" and type(app.time_since_launch) == "function" then
			return app.time_since_launch()
		end

		return 0
	end

	local function alive_off()
		local a = rawget(_G, "HellBoxAlive")

		return type(a) == "table" and type(a.off) == "function" and a.off() == true
	end

	local function is_replaying()
		local np = rawget(_G, "HellBoxNetPlayState")

		return type(np) == "table" and np.active == true
	end

	-- 全数据版隐藏开关：开启后房主不再拦截无 MOD 玩家进房，也不因房内有普通玩家而暂停玩法/数据/修正参数
	local function allow_plain_join_on()
		if not DEV_BUILD or alive_off() then
			return false
		end

		local opts = rawget(_G, "HellBoxOptions")

		return type(opts) == "table" and opts.allow_plain_join == true
	end

	G.allow_plain_join = allow_plain_join_on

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

	local function lobby_get(lobby, key)
		local api = lobby_api(lobby)

		if type(api) ~= "table" or type(api.data) ~= "function" then
			return nil
		end

		local ok, v = pcall(api.data, lobby.lobby, key)

		if ok and type(v) == "string" and not v:match("^%s*$") then
			return v
		end

		return nil
	end

	local function lobby_has(lobby, key)
		return lobby_get(lobby, key) ~= nil
	end

	-- 房主角色的分屏暗号：look_ahead 8～15（整数）、is_reverse = true、active = false，每 0.5 秒换一档，连着往前走两步才算
	-- 偶数 = 模式 1（仅解除视角），奇数 = 模式 3（视角 + 位置）；用于「全部分屏」客机跟随单独版 CameraCTRL 房主。
	local obs = {}

	local function reset_host_cam()
		obs = {}
		G.host_cam_mode = 0
		G.host_cam_game = nil
		G.host_cam_lobby = nil
		G.host_cam_t = -100
	end

	local function avatar_dead(game, unit)
		local hs = EntityAux.state(unit, "health")

		if type(hs) == "table" and hs.is_dead == true then
			return true
		end

		local groups = game.entity_manager and game.entity_manager.component_name_to_contexts
		local hgrp = type(groups) == "table" and groups.health
		local slave = type(hgrp) == "table" and type(hgrp.slave) == "table" and hgrp.slave[unit]

		return type(slave) == "table" and type(slave.state) == "table" and slave.state.is_dead == true
	end

	local function watch_camera(lobby)
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local game = type(sm) == "table" and sm.current_state_name == "game" and sm.state

		if type(game) ~= "table" or type(game.entity_manager) ~= "table" then
			reset_host_cam()

			return
		end

		if G.host_cam_lobby ~= lobby.lobby or G.host_cam_game ~= game then
			reset_host_cam()
			G.host_cam_lobby = lobby.lobby
			G.host_cam_game = game
		end

		local okh, host = pcall(lobby.lobby_host, lobby)

		if not okh or host == nil then
			return
		end

		local groups = game.entity_manager.component_name_to_contexts
		local group = type(groups) == "table" and groups.camera_target

		if type(group) ~= "table" or type(group.slave) ~= "table" then
			return
		end

		local t = now()
		local saw_host_alive = false
		local saw_host_active = false
		local confirmed_mode = 0

		for _, player in ipairs(game.players or {}) do
			local go = player.player_go
			local unit = go and go:exists() and not go:owned() and go:get("avatar_unit")

			if unit and Unit.alive(unit) and EntityAux.owner(unit) == host then
				if not avatar_dead(game, unit) then
					saw_host_alive = true
				end

				local context = group.slave[unit]
				local state = context and context.state
				local value = state and state.look_ahead

				if state and state.active == true and not avatar_dead(game, unit) then
					saw_host_active = true
				end

				if not state or state.active ~= false or state.is_reverse ~= true or type(value) ~= "number"
					or value < 8 or value > 15 or math.abs(value - math.floor(value + 0.5)) > 0.04 then
					obs[unit] = nil
				else
					local iv = math.floor(value + 0.5)
					local phase = math.floor((iv - 8) / 2)
					local mode = (iv % 2 == 1) and 3 or 1
					local p = obs[unit]

					if not p or p.state ~= state or t - p.changed > 2 then
						obs[unit] = { state = state, phase = phase, changed = t, steps = 0, mode = mode }
					else
						if phase ~= p.phase then
							local advance = (phase - p.phase) % 4

							p.steps = (advance == 1 or advance == 2) and math.min(2, p.steps + 1) or 0
							p.phase, p.changed = phase, t
						end

						p.mode = mode

						if p.steps >= 2 then
							G.cam_lobby = lobby.lobby

							if mode > confirmed_mode then
								confirmed_mode = mode
							end
						end
					end
				end
			end
		end

		if confirmed_mode > 0 then
			G.host_cam_mode = confirmed_mode
			G.host_cam_t = t
		elseif saw_host_active then
			-- 房主活着且 camera_target 回到 active=true（团队共享视角）：房主已经关掉单独版分屏
			G.host_cam_mode = 0
		elseif saw_host_alive and (G.host_cam_mode or 0) > 0 and t - (G.host_cam_t or -100) > 4 then
			-- 房主活着但持续超过 4 秒没有暗号（也没在死亡重生）：视为已关掉分屏
			G.host_cam_mode = 0
		end
	end

	local function compute()
		local lobby = lobby_now()

		if not lobby then
			return "solo"
		end

		local okh, is_host = pcall(lobby.is_host, lobby)

		if not okh then
			return "solo"
		elseif is_host then
			return "host"
		end

		local raw_fl = lobby_get(lobby, "hellbox_follow")

		if raw_fl then
			local fl = rawget(_G, "HellBoxFollow")

			if type(fl) == "table" and type(fl.decode) == "function" then
				local ok_d, t = pcall(fl.decode, raw_fl)

				if ok_d and type(t) == "table" then
					if t.hb_on == false then
						return "hellbox_off"
					end

					return "hellbox"
				end
			end
		end

		if lobby_has(lobby, "hellbox_play") or lobby_has(lobby, "hellbox") or lobby_has(lobby, "hb8") or lobby_has(lobby, "hb13") then
			return "hellbox"
		elseif G.cam_lobby ~= nil and G.cam_lobby == lobby.lobby then
			return "camera"
		end

		return "vanilla"
	end

	-- 客机查询房主当前通过单独版 CameraCTRL 广播的实时分屏模式（0 = 关 / 未检测到，1 = 解视角，3 = 解视角 + 解位置）
	function G.host_camera_mode()
		local lobby = lobby_now()

		if not lobby or lobby.lobby ~= G.host_cam_lobby then
			return 0
		end

		local okh, is_host = pcall(lobby.is_host, lobby)

		if not okh or is_host then
			return 0
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local game = type(sm) == "table" and sm.current_state_name == "game" and sm.state

		if not game or game ~= G.host_cam_game then
			return 0
		end

		return G.host_cam_mode or 0
	end

	G.watch_camera = watch_camera

	-- 2026-12-04（批次 0c）整局锁定：下面「房里有普通玩家」一节里定义（G.ok 里要用，先声明）
	local round_step

	-- 客机：换房主后这一局按 HellBox 房间继续（hold），并记下「换房主前这个房间是不是按原版」
	local function round_guest(why)
		if why == "solo" or why == "host" or why == "error" then
			return why
		end

		local r = G.round

		if type(r) == "table" and r.hold and (why == "vanilla" or why == "camera") then
			why = "hellbox"
		end

		local tr = G.track

		if type(tr) == "table" then
			tr.guest_blocked = (why ~= "hellbox") or tr.host_lock == true
		end

		return why
	end

	function G.ok()
		local t = now()
		-- 换了房间马上重算（只比房间句柄，不调 is_valid：custom_modifiers.is_off() 在挨打等高频路径里每次都会问这里）
		local ng = rawget(_G, "NetworkGlobal")
		local lob = type(ng) == "table" and ng.lobby or nil
		local lob_id = type(lob) == "table" and lob.lobby or nil

		if t >= G.next_at or lob_id ~= G.cached_lobby then
			G.next_at = t + 1
			G.cached_lobby = lob_id

			local prev = G.why
			local ok, res = pcall(compute)
			-- 读不出来（引擎接口变了之类）当能用，不因为这里出错把功能全关掉
			local why = ok and res or "error"

			-- 2026-12-04（批次 0c）：这一局里换了房主、读不到新房主的 HellBox 记号时，这一局仍当 HellBox 房间
			if round_step then
				pcall(round_step)

				local okg, w2 = pcall(round_guest, why)

				if okg and type(w2) == "string" then
					why = w2
				end
			end

			G.why = why
			G.last = (why == "solo" or why == "host" or why == "hellbox" or why == "error")

			if not ok and rawget(_G, "HellBoxLog") then
				pcall(HellBoxLog, "room_gate", tostring(res))
			elseif prev ~= why and rawget(_G, "HellBoxLog") then
				pcall(HellBoxLog, "room_gate", string.format("房间类型 %s → %s", tostring(prev), tostring(why)), "INFO")
			end
		end

		return G.last
	end

	-- 当普通房间客机的唯一入口：普通房间 = 房主没装 HellBox，或装了但关着；只开单独版 CameraCTRL 也算普通房间。
	function G.plain_guest()
		return not G.ok()
	end

	function G.room_kind()
		G.ok()

		return G.why
	end

	-- ---------------------------------------------------------------- 房里有普通玩家（2026-12-04 批次 0b）
	local function gate_log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "room_gate", msg, "INFO")
		end
	end

	local function cur_lobby_id()
		local ng = rawget(_G, "NetworkGlobal")
		local lob = type(ng) == "table" and ng.lobby or nil

		return type(lob) == "table" and lob.lobby or nil
	end

	local function sync_lobby_tables(lob_id)
		if lob_id ~= G.peer_lobby then
			G.peer_lobby = lob_id
			G.join_hb = {}
			G.peer_first_seen = {}
			G.peer_hb_sure = {}
		end
	end

	local function my_peer()
		local net = rawget(_G, "Network")

		if type(net) ~= "table" or type(net.peer_id) ~= "function" then
			return nil
		end

		local ok, p = pcall(net.peer_id)

		return ok and p or nil
	end

	local function current_state_now()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if type(sm) ~= "table" then
			return nil
		end

		if type(sm.get_current_state) == "function" then
			local ok, st = pcall(sm.get_current_state, sm)

			if ok and type(st) == "table" then
				return st
			end
		end

		return type(sm.state) == "table" and sm.state or nil
	end

	-- 返回：是不是 HellBox 玩家、是不是有凭据（成员数据 / 进房记号；只靠「刚来 10 秒内不知道」放行的算没凭据）
	local function peer_is_hb(lobby, peer, t)
		if lobby and lobby.backend_type == "STEAM" then
			local sl = rawget(_G, "SteamLobby")

			if type(sl) == "table" and type(sl.member_data) == "function" then
				local ok_m, v = pcall(sl.member_data, lobby.lobby, peer, ALIVE_KEY)

				if ok_m then
					if v == "1" then
						return true, true
					elseif v == "0" then
						return false, true
					end
				end
			end
		end

		local j = G.join_hb[peer]

		if j ~= nil then
			return j == true, true
		end

		local first = G.peer_first_seen[peer]

		if first == nil then
			G.peer_first_seen[peer] = t

			return true, false
		end

		return (t - first) <= 10, false
	end

	-- 当前 state 里除自己和本地分屏 2P 以外的其他人（已生成角色的看 player_go 的 owner，刚被接受的看 reserved_info）
	local function other_peers(st)
		local me = my_peer()
		local seen = {}
		local out = {}

		for _, pl in ipairs(st.players) do
			if type(pl) == "table" then
				local peer = nil
				local go = pl.player_go
				local has_go = false

				if go ~= nil and type(go.exists) == "function" then
					local oke, exists = pcall(go.exists, go)

					has_go = oke and exists == true
				end

				if has_go then
					local is_owned = false

					if type(go.owned) == "function" then
						local oko, owned = pcall(go.owned, go)

						is_owned = oko and owned == true
					end

					if not is_owned and type(go.owner) == "function" then
						local okw, owner = pcall(go.owner, go)

						if okw and owner ~= nil then
							peer = owner
						end
					end
				else
					local res = pl.reserved_info

					if type(res) == "table" and res.peer_id ~= nil then
						peer = res.peer_id
					end
				end

				if peer ~= nil and (me == nil or peer ~= me) and not seen[peer] then
					seen[peer] = true
					out[#out + 1] = peer
				end
			end
		end

		return out
	end

	-- 返回：有没有普通玩家（nil = 过渡 state 没有 players 表，保持上一次）、普通玩家列表、本机是不是要判断的房主
	-- r = 这一局的记录（不在一局里为 nil）：r.hb_seen 里的人这一局确认过开着 HellBox，后来关了也不算普通玩家（批次 0d）
	local function compute_mixed(t, r)
		local lobby = lobby_now()

		if not lobby or alive_off() or is_replaying() or allow_plain_join_on() then
			return false, {}, false
		end

		local okh, is_host = pcall(lobby.is_host, lobby)

		if not okh or not is_host then
			return false, {}, false
		end

		local st = current_state_now()

		if type(st) ~= "table" or type(st.players) ~= "table" then
			return nil, nil, true -- 过渡 state 没有 players 表：保持上一次结果
		end

		local plain = {}
		local sure = {}
		local seen = type(r) == "table" and type(r.hb_seen) == "table" and r.hb_seen or nil

		for _, peer in ipairs(other_peers(st)) do
			local yes, certain = peer_is_hb(lobby, peer, t)

			if yes and certain then
				sure[peer] = true

				if seen then
					seen[peer] = true
				end
			elseif not yes and seen and seen[peer] then
				-- 这一局里确认过开着 HellBox，现在心跳断了 / 关了：这一局不算普通玩家（回飞船再看）
				yes = true

				if type(r.hb_held) == "table" and not r.hb_held[peer] then
					r.hb_held[peer] = true
					gate_log(string.format("%s 这一局开着 HellBox、现在关了：这一局照 HellBox 玩家算，回飞船再看", tostring(peer)))
				end
			end

			if not yes then
				plain[#plain + 1] = tostring(peer)
			end
		end

		-- 最近一次确认开着 HellBox 的人（飞船上最后一次的这份，开局时抄进这一局的 hb_seen）
		G.peer_hb_sure = sure

		return #plain > 0, plain, true
	end

	-- ---------------------------------------------------------------- 整局锁定（2026-12-04 批次 0c）

	local function state_name_now()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if type(sm) ~= "table" then
			return nil
		end

		if type(sm.get_current_state_name) == "function" then
			local ok, n = pcall(sm.get_current_state_name, sm)

			if ok and type(n) == "string" then
				return n
			end
		end

		return type(sm.current_state_name) == "string" and sm.current_state_name or nil
	end

	-- 每次 G.ok / G.mixed 重算时走一次：开局建这一局的记录、回飞船清掉；跟踪房主是谁，发现换房主时按规则接手。
	-- 返回这一局的记录（不在一局里返回 nil）。
	--   G.round：这一局（key = 关卡 state 表）：mixed_lock 房主整局锁定、hold 客机换房主后仍当 HellBox 房间
	--   G.track：这个房间（换房间清掉）：host_peer 房主是谁、guest_blocked 当客机时最近一次是不是按原版、host_lock 房主发的 hb_lock
	round_step = function()
		local lob_id = cur_lobby_id()
		local name = state_name_now()
		local r = G.round

		if lob_id == nil or is_replaying() then
			if r then
				gate_log("没有房间 / 回放：这一局的锁定记录清掉")
			end

			G.round = nil
			G.track = nil

			return nil
		end

		local tr = G.track

		if type(tr) ~= "table" or tr.lobby ~= lob_id then
			tr = { lobby = lob_id, guest_blocked = G.why ~= "hellbox", host_lock = false }
			G.track = tr
		end

		if name == "game" then
			local st = current_state_now()

			if type(st) == "table" and (type(r) ~= "table" or r.key ~= st or r.lobby ~= lob_id) then
				-- 开局：沿用进关卡前最后一次实际判断（房主：房里有没有普通玩家）
				-- 批次 0d：开局前最后一次在飞船上确认开着 HellBox 的人，这一局里后来关了也不算普通玩家
				local seen = {}

				if G.peer_lobby == lob_id then
					for peer, yes in pairs(G.peer_hb_sure or {}) do
						if yes then
							seen[peer] = true
						end
					end
				end

				r = {
					key = st,
					lobby = lob_id,
					mixed_lock = G.mixed_live == true,
					hold = false,
					inherit = false,
					hb_seen = seen,
					hb_held = {},
				}
				G.round = r
				gate_log(string.format("这一局开始：%s", r.mixed_lock and "房里有普通玩家，这一局按原版到底" or "按当前房间规则"))
			end
		elseif type(r) == "table" and ROUND_KEEP[name or ""] and r.lobby == lob_id then
			-- 结算画面 / 过场：还在这一局里
		elseif type(r) == "table" then
			gate_log("回到飞船（或离开这一局）：整局锁定解除，重新看房里有没有普通玩家")
			G.round = nil
			r = nil
		end

		if type(r) ~= "table" then
			r = nil
		end

		local lobby = lobby_now()

		if not lobby then
			return r
		end

		local okh, host_peer = pcall(lobby.lobby_host, lobby)
		local okm, me_host = pcall(lobby.is_host, lobby)

		me_host = okm and me_host == true

		-- 先用换房主之前记下的状态判断换房主，再读新的 hb_lock
		if okh and host_peer ~= nil and tr.host_peer == nil then
			tr.host_peer = host_peer
		elseif okh and host_peer ~= nil and host_peer ~= tr.host_peer then
			local was_blocked = tr.guest_blocked == true or tr.host_lock == true

			tr.host_peer = host_peer

			if me_host then
				if was_blocked or (r and r.mixed_lock) then
					if r then
						r.mixed_lock = true
					end

					gate_log(string.format("换房主到我：换之前%s已经按原版%s", r and "这一局" or "房间",
						r and "，这一局继续按原版" or ""))
				else
					-- 老房主那边是 HellBox 房间、没有普通玩家：房里原有的人都当 HellBox 玩家（等于他们带着 HellBox 记号进的我的房），
					-- 局域网没有成员数据也不会 10 秒后被当成原版。之后新进来的人照常看进房记号。
					sync_lobby_tables(lob_id)

					local st = current_state_now()
					local n = 0

					if type(st) == "table" and type(st.players) == "table" then
						for _, peer in ipairs(other_peers(st)) do
							if G.join_hb[peer] == nil then
								G.join_hb[peer] = true
							end

							n = n + 1
						end
					end

					-- 批次 0d：这一局沿用老房主的配置到结束（data_live / hellbox_follow / hellbox_play 问 G.inherit_round()）
					if r then
						r.inherit = true

						if type(r.hb_seen) == "table" then
							for peer in pairs(G.join_hb) do
								if G.join_hb[peer] == true then
									r.hb_seen[peer] = true
								end
							end
						end
					end

					gate_log(string.format("换房主到我：房里原有 %d 人都当 HellBox 玩家%s", n,
						r and "，这一局沿用原房主的配置打到结束，回飞船再换成我的设置" or ""))
				end
			elseif r then
				r.hold = not was_blocked
				gate_log(string.format("这一局中途换房主（新房主 %s）：%s", tostring(host_peer),
					r.hold and "这一局仍按 HellBox 房间继续" or "换之前已经按原版，这一局继续按原版"))
			else
				gate_log(string.format("换房主（新房主 %s）：在飞船上，按新房主的房间数据判断", tostring(host_peer)))
			end
		end

		if not me_host then
			tr.host_lock = lobby_get(lobby, LOCK_KEY) == "1"
		end

		return r
	end

	function G.mixed()
		local t = now()
		local lob_id = cur_lobby_id()

		if t >= G.mixed_next_at or lob_id ~= G.mixed_lobby then
			local lobby_changed = (lob_id ~= G.mixed_lobby)

			G.mixed_next_at = t + 1
			G.mixed_lobby = lob_id
			sync_lobby_tables(lob_id)

			local prev = G.mixed_last
			local prev_live = G.mixed_live
			local okr, r = pcall(round_step)

			if not okr then
				gate_log("round err: " .. tostring(r))
				r = nil
			end

			local ok, res, peers, eligible = pcall(compute_mixed, t, r)

			if not ok then
				if rawget(_G, "HellBoxLog") then
					pcall(HellBoxLog, "room_gate", "mixed err: " .. tostring(res))
				end

				if lobby_changed then
					G.mixed_live = false
					G.mixed_peers = {}
				end
			elseif res == nil then
				if lobby_changed then
					G.mixed_live = false
					G.mixed_peers = {}
				end
			else
				G.mixed_live = res == true
				G.mixed_peers = type(peers) == "table" and peers or {}
			end

			-- 整局锁定：本机是要判断的房主、且在一局里时，这一局出现过普通玩家就一直按原版到这一局结束
			local locked = false
			local eligible_now = ok and eligible == true

			if type(r) == "table" then
				if eligible_now and G.mixed_live then
					r.mixed_lock = true
				end

				-- 出错时保持锁；不是要判断的房主（客机 / 本机 HellBox 关着）时不锁
				locked = r.mixed_lock == true and (not ok or eligible_now)
			end

			G.mixed_last = G.mixed_live == true or locked

			if G.mixed_last ~= prev and rawget(_G, "HellBoxLog") then
				if G.mixed_last then
					if G.mixed_live then
						pcall(HellBoxLog, "room_gate", "房里有普通玩家：玩法 / 数据 / 修正参数暂停（peers=" .. table.concat(G.mixed_peers, ",") .. "）", "INFO")
					else
						pcall(HellBoxLog, "room_gate", "这一局按原版到底（整局锁定）：玩法 / 数据 / 修正参数暂停", "INFO")
					end
				else
					if allow_plain_join_on() then
						pcall(HellBoxLog, "room_gate", "已关闭无 MOD 玩家检测：玩法 / 数据 / 修正参数恢复", "INFO")
					else
						pcall(HellBoxLog, "room_gate", "普通玩家都走了：玩法 / 数据 / 修正参数恢复", "INFO")
					end
				end
			elseif G.mixed_last and prev_live and not G.mixed_live then
				gate_log("普通玩家都走了，但这一局有过普通玩家：这一局剩下时间仍按原版，回飞船再看")
			end
		end

		return G.mixed_last
	end

	-- 房主：现在是因为「这一局有过普通玩家」锁着（普通玩家已经走了），不是房里还有普通玩家
	function G.mixed_round()
		return G.mixed() == true and G.mixed_live ~= true
	end

	-- 2026-12-04（批次 0d）：这一局中途换我当房主、换之前是 HellBox 房间且没锁 → 这一局沿用老房主的配置到结束（回飞船为假）
	-- 换房主刚发生时马上认出来（不等 G.mixed 的 1 秒缓存），免得各模块先按自己的设置广播一下
	function G.inherit_round()
		G.mixed()

		local tr = G.track
		local lobby = lobby_now()

		if lobby and type(tr) == "table" and tr.lobby == lobby.lobby then
			local okh, hp = pcall(lobby.lobby_host, lobby)

			if okh and hp ~= nil and hp ~= tr.host_peer then
				pcall(round_step)
			end
		end

		local r = G.round

		if type(r) ~= "table" or r.inherit ~= true or is_replaying() then
			return false
		end

		return r.lobby == cur_lobby_id()
	end

	-- 批次 0d：当客机、这一局中途换了别人当房主、换之前是 HellBox 房间（hold）→ 新房主的数据还没发过来时各模块照留着的那份
	function G.hold_round()
		G.ok()

		local r = G.round

		return type(r) == "table" and r.hold == true and r.lobby == cur_lobby_id() and not is_replaying()
	end

	-- 批次 0d：现在是不是在一局里（进关卡到回飞船；客机 / 房主都算）。各模块用它决定留着的老房主配置什么时候清掉
	function G.in_round()
		G.mixed()

		local r = G.round

		return type(r) == "table" and r.lobby == cur_lobby_id()
	end

	function G.plain_peers()
		G.mixed()

		local out = {}

		for i, p in ipairs(G.mixed_peers or {}) do
			out[i] = p
		end

		return out
	end

	-- 2026-12-04（批次 0b）：玩法 / 数据 / 修正参数 / 房主定配装一律不生效的统一入口
	function G.play_blocked()
		return G.plain_guest() or G.mixed()
	end

	-- ---------------------------------------------------------------- 开了玩法的房间判断 + 进房拦人
	local function hex_room_inner()
		if alive_off() then
			return false, "off"
		end

		if G.mixed() then
			return false, "mixed"
		end

		local reasons = {}
		local play = rawget(_G, "HellBoxPlay")

		if type(play) == "table" and type(play.hex_play) == "function" and play.hex_play() == true then
			reasons[#reasons + 1] = "play"
		end

		local dl = rawget(_G, "HellBoxDataLive")

		if type(dl) == "table" and type(dl.hex_data) == "function" then
			local yes, items = dl.hex_data()

			if yes == true then
				if type(items) == "string" and items ~= "" then
					reasons[#reasons + 1] = "data(" .. items .. ")"
				else
					reasons[#reasons + 1] = "data"
				end
			end
		end

		local hl = rawget(_G, "HellBoxHostLoadout")

		if type(hl) == "table" and hl.role == "host" and hl.rule ~= nil then
			reasons[#reasons + 1] = "limit"
		end

		return #reasons > 0, table.concat(reasons, ",")
	end

	function G.hex_room()
		local ok, yes, reasons = pcall(hex_room_inner)

		if not ok then
			if rawget(_G, "HellBoxLog") then
				pcall(HellBoxLog, "room_gate", "hex_room err: " .. tostring(yes))
			end

			return false, "error"
		end

		return yes == true, reasons or ""
	end

	local function is_hb_client(eh)
		if type(eh) ~= "string" then
			return false
		end

		return eh:find("|hb8", 1, true) ~= nil
			or eh:find("|hb13", 1, true) ~= nil
			or eh:find("|hbx", 1, true) ~= nil
	end

	local function is_host_now()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or type(lobby.is_host) ~= "function" then
			return false
		end

		local ok, host = pcall(lobby.is_host, lobby)

		return ok and host == true
	end

	local function check_join_deny(engine_hash)
		if not is_host_now() or alive_off() or is_replaying() or allow_plain_join_on() then
			return false, ""
		end

		local hex, reasons = G.hex_room()

		if not hex then
			return false, ""
		end

		if is_hb_client(engine_hash) then
			return false, ""
		end

		return true, reasons
	end

	local function wrap_join(name)
		local cls = rawget(_G, name)

		if type(cls) ~= "table" or rawget(cls, "_hb_gate_join") or type(cls.rpc_on_join_request) ~= "function" then
			return
		end

		local orig = cls.rpc_on_join_request

		cls.rpc_on_join_request = function(self, peer, game_hash, engine_hash, np_id, num_local, ...)
			pcall(function()
				sync_lobby_tables(cur_lobby_id())

				if peer ~= nil then
					G.join_hb[peer] = is_hb_client(engine_hash)
				end
			end)

			local ok, deny, reasons = pcall(check_join_deny, engine_hash)

			if ok and deny then
				if type(self) == "table" and type(self.network_router) == "table"
					and type(self.network_router.transmit_to) == "function" then
					pcall(self.network_router.transmit_to, self.network_router, peer, "rpc_on_join_denied", "network_join_denied_wrong_version")
				end

				if rawget(_G, "HellBoxLog") then
					pcall(HellBoxLog, "room_gate", string.format("deny non-HellBox %s (%s, reasons=%s)", tostring(peer), name, tostring(reasons)), "INFO")
				end

				return
			elseif not ok and rawget(_G, "HellBoxLog") then
				pcall(HellBoxLog, "room_gate", "join gate err (" .. name .. "): " .. tostring(deny))
			end

			return orig(self, peer, game_hash, engine_hash, np_id, num_local, ...)
		end
		rawset(cls, "_hb_gate_join", true)

		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "room_gate", "join gate hooked " .. name, "INFO")
		end
	end

	local function install_join_hooks()
		for _, name in ipairs(JOIN_STATES) do
			wrap_join(name)
		end
	end

	-- ---------------------------------------------------------------- 8p 未装时的 |hbx engine_hash 标记
	local function strip_hbx(eh)
		if type(eh) ~= "string" then
			return eh
		end

		local s = eh

		while s:sub(-#SIG_HBX) == SIG_HBX do
			s = s:sub(1, -#SIG_HBX - 1)
		end

		return s
	end

	local function mark_engine_hash()
		local mp = rawget(_G, "HellBox8P")

		if type(mp) == "table" and mp.on == true then
			return
		end

		local eh = rawget(_G, "BUILD_ENGINE_HASH")

		if type(eh) ~= "string" then
			return
		end

		if G.base_engine_hash == nil then
			G.base_engine_hash = strip_hbx(eh)
		end

		local want = (not alive_off()) and (G.base_engine_hash .. SIG_HBX) or G.base_engine_hash

		if eh ~= want then
			rawset(_G, "BUILD_ENGINE_HASH", want)
		end
	end

	local function publish_member_alive()
		local lobby = lobby_now()
		local sl = rawget(_G, "SteamLobby")

		if not lobby or lobby.backend_type ~= "STEAM" or type(sl) ~= "table" or type(sl.set_member_data) ~= "function" then
			return
		end

		local want = alive_off() and "0" or "1"

		if G.alive_pub ~= want or G.alive_pub_lobby ~= lobby.lobby then
			if pcall(sl.set_member_data, lobby.lobby, ALIVE_KEY, want) then
				G.alive_pub = want
				G.alive_pub_lobby = lobby.lobby
			end
		end
	end

	-- 2026-12-04（批次 0c）：房主每秒把「这一局锁成原版」写进房间数据 hb_lock（变了就写，另外每 30 秒补写一次），
	-- 客机记在这一局里，中途换房主时用来判断这一局接着按 HellBox 还是按原版
	local function publish_lock()
		local lobby = lobby_now()

		if not lobby or is_replaying() then
			return
		end

		local okh, is_host = pcall(lobby.is_host, lobby)

		if not okh or not is_host then
			G.lock_pub = nil

			return
		end

		local api = lobby_api(lobby)

		if not api or type(api.set_data) ~= "function" then
			return
		end

		local want = (not alive_off() and G.mixed() == true) and "1" or "0"
		local t = now()

		if G.lock_pub ~= want or G.lock_pub_lobby ~= lobby.lobby or t >= (G.lock_pub_at or -1) then
			if pcall(api.set_data, lobby.lobby, LOCK_KEY, want) then
				G.lock_pub = want
				G.lock_pub_lobby = lobby.lobby
				G.lock_pub_at = t + 30
			end
		end
	end

	G.install_join_hooks = install_join_hooks
	G.mark_engine_hash = mark_engine_hash
	G.publish_member_alive = publish_member_alive
	G.publish_lock = publish_lock
	G.round_step = function()
		return round_step()
	end
	pcall(install_join_hooks)
	pcall(mark_engine_hash)

	-- 客机在任务里时每 0.25 秒看一眼房主的分屏暗号；每秒幂等补装进房拦人挂钩并同步 |hbx（WorldManager.update 每帧走；只包一次）
	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_hb_room_gate") then
		local orig = wm.update
		local watch_at = -1
		local gate_at = -1

		wm.update = function(self, dt, ...)
			local t = now()

			if t >= watch_at then
				watch_at = t + 0.25

				pcall(function()
					local lobby = lobby_now()

					if not lobby then
						reset_host_cam()

						return
					end

					local okh, is_host = pcall(lobby.is_host, lobby)

					-- 只要当客机，持续观察房主角色上的单独版 CameraCTRL 分屏暗号（不管房主装没装 HellBox）
					if okh and not is_host then
						watch_camera(lobby)
					else
						reset_host_cam()
					end
				end)
			end

			if t >= gate_at then
				gate_at = t + 1
				pcall(install_join_hooks)
				pcall(mark_engine_hash)
				pcall(publish_member_alive)
				pcall(publish_lock)
			end

			return orig(self, dt, ...)
		end
		rawset(wm, "_hb_room_gate", true)
	end
end
