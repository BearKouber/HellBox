-- [hellbox net conflict] 网络冲突显示（2026-11-29）：
-- 在「显示」页提供「网络冲突显示」开关（hop.txt 的 net_conflict_show，热生效）。
-- 开启后，持续轻量记录房间内各成员（peer_id -> 玩家名）、会话内已同步成员与延迟（仅对 session:peers() 内成员调 Network.ping，
-- 遵循引擎安全约定不碰未建连 peer），以及断线前刚掉线/高延迟/未同步成功的成员。
-- 当因网络不稳定或 P2P 冲突掉出房间（disconnect_connection_lost / disconnect_network_fatal_error / disconnect_session /
-- network_join_session_denied）或进房握手失败时，把笼统的「失去连接」直接改写为「与 <玩家名> 断开连接」，并写入 game.log 便于排查。
do
	local G = HellBoxNetConflict or {}

	HellBoxNetConflict = G
	G.names = G.names or {}          -- peer_id -> 玩家名
	G.pings = G.pings or {}          -- peer_id -> { rtt, max_rtt, bad, t }
	G.lobby_peers = G.lobby_peers or {}
	G.session_peers = G.session_peers or {}
	G.dropped = G.dropped or {}      -- { { peer, name, rtt, t }, ... }
	G.host_peer = G.host_peer or nil
	G.host_name = G.host_name or nil
	G.join_room_name = G.join_room_name or nil
	G.last_sample_t = G.last_sample_t or 0
	G.pending_detail = G.pending_detail or nil

	local DISCONNECT_KEYS = {
		disconnect_connection_lost = true,
		disconnect_network_fatal_error = true,
		disconnect_session = true,
		network_join_session_denied = true,
	}

	local function log(text)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "net_conflict", text)
		end
	end

	local function is_on()
		local hop = rawget(_G, "HellBoxHop")
		local cfg = hop and hop.config
		-- 兼容老配置未写字段时默认开启，仅显式为 "0" 时关闭
		return not (type(cfg) == "table" and cfg.net_conflict_show == "0")
	end

	local function is_zh()
		local boot = rawget(_G, "Boot")
		local lang = type(boot) == "table" and boot.language or nil
		if lang == "chs" or lang == "ch" then
			return true
		end
		local hop = rawget(_G, "HellBoxHop")
		local cfg = hop and hop.config
		if type(cfg) == "table" and cfg.lang == "zh" then
			return true
		end
		return lang == nil
	end

	local function current_state()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if type(sm) == "table" then
			return sm.current_state_name, sm.state
		end
		return nil, nil
	end

	local function valid_lobby()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby
		if type(lobby) ~= "table" or not lobby.lobby or type(lobby.is_valid) ~= "function" then
			return nil
		end
		local ok_v, valid = pcall(lobby.is_valid, lobby)
		return (ok_v and valid) and lobby or nil
	end

	local function network_ready()
		if valid_lobby() ~= nil then
			return true
		end
		local _, state = current_state()
		local nsh = type(state) == "table" and state.network_session_handler
		return type(nsh) == "table" and nsh.session ~= nil
	end

	local function my_peer()
		if not network_ready() then
			return nil
		end
		local net = rawget(_G, "Network")
		if type(net) == "table" and type(net.peer_id) == "function" then
			local ok, p = pcall(net.peer_id)
			if ok and p then
				return p
			end
		end
		return nil
	end

	local function clean_name(s)
		if type(s) ~= "string" then
			return nil
		end
		s = s:match("^%s*(.-)%s*$")
		if s == "" then
			return nil
		end
		return s
	end

	local function remember_name(peer, name)
		if peer == nil then
			return
		end
		local n = clean_name(name)
		if n then
			G.names[peer] = n
		elseif not G.names[peer] then
			local steam = rawget(_G, "Steam")
			if type(steam) == "table" and type(steam.user_name) == "function" then
				local ok, sn = pcall(steam.user_name, peer)
				sn = ok and clean_name(sn) or nil
				if sn then
					G.names[peer] = sn
				end
			end
		end
	end

	local function peer_label(peer)
		if peer == nil then
			return nil
		end
		remember_name(peer, nil)
		local n = G.names[peer]
		if n then
			return n
		end
		local s = tostring(peer)
		if #s > 10 then
			return "ID:" .. s:sub(-6)
		end
		return s
	end

	local function now_sec()
		local app = rawget(_G, "Application")
		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local ok, t = pcall(app.time_since_launch)
			if ok and type(t) == "number" then
				return t
			end
		end
		return os.clock()
	end

	local function record_drop(peer)
		if peer == nil or peer == my_peer() then
			return
		end
		local t = now_sec()
		local pinfo = G.pings[peer]
		local entry = {
			peer = peer,
			name = peer_label(peer),
			rtt = pinfo and pinfo.rtt or nil,
			t = t,
		}
		G.dropped[#G.dropped + 1] = entry
		while #G.dropped > 12 do
			table.remove(G.dropped, 1)
		end
	end

	local function sample_network()
		local t = now_sec()
		if t - (G.last_sample_t or 0) < 0.45 then
			return
		end
		G.last_sample_t = t

		local sname, state = current_state()
		if type(state) ~= "table" or sname == "logos" or sname == "cutscene" or sname == "main_menu" then
			return
		end
		if not network_ready() then
			return
		end
		local me = my_peer()

		-- 1) 从玩家列表收集 peer_id -> 名字
		for _, pl in ipairs(state.players or {}) do
			if type(pl) == "table" then
				local go = pl.player_go
				if go and type(go.exists) == "function" then
					local ok_e, ex = pcall(go.exists, go)
					if ok_e and ex then
						local ok_o, owner = pcall(go.owner, go)
						local ok_n, nm = pcall(go.get, go, "name")
						if ok_o and owner then
							remember_name(owner, ok_n and nm or pl.name)
						end
					end
				elseif pl.peer_id then
					remember_name(pl.peer_id, pl.name)
				end
			end
		end

		-- 2) 读取 SteamLobby 成员与房主
		local lobby_wrap = valid_lobby()
		local cur_lobby_peers = {}
		if type(lobby_wrap) == "table" then
			if type(lobby_wrap.lobby_host) == "function" then
				local ok_h, host = pcall(lobby_wrap.lobby_host, lobby_wrap)
				if ok_h and host then
					G.host_peer = host
					remember_name(host, nil)
					G.host_name = G.names[host] or G.host_name
				end
			end
			local raw_lobby = lobby_wrap.lobby
			local sl = rawget(_G, "SteamLobby")
			if raw_lobby and type(sl) == "table" and type(sl.members) == "function" then
				local ok_m, members = pcall(sl.members, raw_lobby)
				if ok_m and type(members) == "table" then
					for _, p in ipairs(members) do
						if p ~= nil and p ~= me then
							cur_lobby_peers[p] = true
							remember_name(p, nil)
						end
					end
				end
			end
		end
		if next(cur_lobby_peers) then
			G.lobby_peers = cur_lobby_peers
		end

		-- 3) 读取当前 GameSession 已同步 peer 及延迟（只对 session:peers() 调用 Network.ping）
		local nsh = state.network_session_handler
		local cur_sess = {}
		if type(nsh) == "table" then
			local ok_he, herr = pcall(nsh.is_host_error, nsh)
			G.last_host_error = ok_he and herr == true
			local sess = nsh.session
			if sess and type(sess.peers) == "function" then
				local ok_p, peers = pcall(sess.peers, sess)
				if ok_p and type(peers) == "table" then
					local net = rawget(_G, "Network")
					for _, p in ipairs(peers) do
						if p ~= nil and p ~= me then
							cur_sess[p] = true
							remember_name(p, nil)
							if type(net) == "table" and type(net.ping) == "function" then
								local ok_pg, val = pcall(net.ping, p)
								if ok_pg and type(val) == "number" then
									local rtt = math.floor(val * 2000 + 0.5)
									local rec = G.pings[p] or { max_rtt = 0, bad = 0 }
									rec.rtt = rtt
									if rtt > (rec.max_rtt or 0) then
										rec.max_rtt = rtt
									end
									if rtt <= 0 or rtt >= 250 then
										rec.bad = (rec.bad or 0) + 1
									else
										rec.bad = math.max(0, (rec.bad or 0) - 1)
									end
									rec.t = t
									G.pings[p] = rec
								end
							end
						end
					end
				end
			end
		end

		-- 检测刚刚从 session 中消失的 peer
		for p in pairs(G.session_peers) do
			if not cur_sess[p] then
				record_drop(p)
			end
		end
		if next(cur_sess) or (sname == "game" or sname == "menu") then
			G.session_peers = cur_sess
		end
	end

	local function unique_names(list, limit)
		local seen, out = {}, {}
		for _, item in ipairs(list) do
			if type(item) == "string" and item ~= "" and not seen[item] then
				seen[item] = true
				out[#out + 1] = item
				if limit and #out >= limit then
					break
				end
			end
		end
		return out
	end

	-- 分析本次掉线/冲突最可能的关联玩家，返回 { names = {...}, reason = ..., rtt = ... } 或 nil
	local function diagnose(msg_key)
		local t = now_sec()
		local me = my_peer()

		-- 1) 在 Steam 大厅里但未能进入/同步到 GameSession 的成员（典型 P2P 冲突对象）
		local unsynced = {}
		for p in pairs(G.lobby_peers) do
			if p ~= me and not G.session_peers[p] then
				unsynced[#unsynced + 1] = peer_label(p)
			end
		end
		unsynced = unique_names(unsynced, 3)
		if #unsynced > 0 and (msg_key == "network_join_session_denied" or msg_key == "disconnect_session" or msg_key == "disconnect_network_fatal_error") then
			return { names = unsynced, reason = "unsynced" }
		end

		-- 2) 最近 8 秒内刚刚掉线的具体成员
		local recent = {}
		local recent_rtt
		for i = #G.dropped, 1, -1 do
			local d = G.dropped[i]
			if d and (t - d.t) <= 8 and d.name then
				recent[#recent + 1] = d.name
				if not recent_rtt and d.rtt and d.rtt > 0 then
					recent_rtt = d.rtt
				end
			end
		end
		recent = unique_names(recent, 2)
		if #recent > 0 then
			return { names = recent, reason = "dropped", rtt = recent_rtt }
		end

		-- 3) 明确高延迟 / 连接异常的会话成员（rtt >= 220ms 或异常次数 >= 2）
		local worst_p, worst_rtt, worst_score = nil, nil, 0
		for p, rec in pairs(G.pings) do
			if p ~= me and (t - (rec.t or 0)) <= 12 then
				local rtt = rec.rtt or 0
				local score = (rec.bad or 0) * 100 + rtt
				if (rtt >= 220 or (rec.bad or 0) >= 2) and score > worst_score then
					worst_score = score
					worst_p = p
					worst_rtt = rtt
				end
			end
		end
		if worst_p then
			return { names = { peer_label(worst_p) }, reason = "unstable", rtt = worst_rtt }
		end

		-- 4) 房主失联 / 非房主掉线兜底：指出房主（排除自己当房主的情况）
		if G.host_peer and G.host_peer ~= me then
			local hname = peer_label(G.host_peer) or G.host_name or G.join_room_name
			if hname then
				local hrec = G.pings[G.host_peer]
				return { names = { hname }, reason = "host", rtt = hrec and hrec.rtt or nil }
			end
		end

		-- 5) 若刚才进房记录了目标房名（如握手超时还没拿到 peer）
		if clean_name(G.join_room_name) then
			return { names = { clean_name(G.join_room_name) }, reason = "room" }
		end

		return nil
	end

	local function format_conflict(diag)
		if not diag or not diag.names or #diag.names == 0 then
			return nil
		end
		local who = table.concat(diag.names, "、")
		local who_en = table.concat(diag.names, ", ")
		if is_zh() then
			local suffix = ""
			if diag.reason == "host" then
				suffix = "（房主）"
			end
			if type(diag.rtt) == "number" and diag.rtt >= 180 then
				return string.format("与 %s%s 断开连接（网络不稳定，延迟 %dms）", who, suffix, diag.rtt)
			elseif diag.reason == "unsynced" then
				return string.format("与 %s 断开连接（P2P 网络冲突）", who)
			end
			return string.format("与 %s%s 断开连接", who, suffix)
		else
			local suffix = (diag.reason == "host") and " (Host)" or ""
			if type(diag.rtt) == "number" and diag.rtt >= 180 then
				return string.format("Disconnected from %s%s (unstable, %dms)", who_en, suffix, diag.rtt)
			elseif diag.reason == "unsynced" then
				return string.format("Disconnected from %s (P2P network conflict)", who_en)
			end
			return string.format("Disconnected from %s%s", who_en, suffix)
		end
	end

	local function snapshot_diag(msg_key)
		pcall(sample_network)
		local diag = diagnose(msg_key)
		local text = format_conflict(diag)
		if text then
			G.pending_detail = { key = msg_key, text = text, t = now_sec() }
			log(string.format("disconnect key=%s -> %s (reason=%s)", tostring(msg_key), text, tostring(diag and diag.reason)))
		else
			log(string.format("disconnect key=%s -> no specific peer identified", tostring(msg_key)))
		end
	end

	local function hook_classes()
		-- 1) StateTransition.on_enter：在切回主菜单、旧网络状态刚要销毁的瞬间抓取诊断快照
		local st = rawget(_G, "StateTransition")
		if type(st) == "table" and type(st.on_enter) == "function" and not rawget(st, "_hb_net_conflict") then
			local orig = st.on_enter
			st.on_enter = function(self, params, ...)
				if type(params) == "table" and params.wanted_state == "main_menu" and DISCONNECT_KEYS[params.message] then
					pcall(snapshot_diag, params.message)
				end
				return orig(self, params, ...)
			end
			rawset(st, "_hb_net_conflict", true)
		end

		-- 2) StateMainMenu.on_enter：把「失去连接」弹窗直接替换为具体与某人断开连接
		local smm = rawget(_G, "StateMainMenu")
		if type(smm) == "table" and type(smm.on_enter) == "function" and not rawget(smm, "_hb_net_conflict") then
			local orig = smm.on_enter
			smm.on_enter = function(self, params, ...)
				local r = { orig(self, params, ...) }
				pcall(function()
					if not is_on() then
						return
					end
					local msg_key = type(params) == "table" and params.message or nil
					if msg_key and DISCONNECT_KEYS[msg_key] then
						local pd = G.pending_detail
						if pd and pd.key == msg_key and (now_sec() - (pd.t or 0)) <= 15 and pd.text then
							self.info_message = pd.text
						else
							local text = format_conflict(diagnose(msg_key))
							if text then
								self.info_message = text
							end
						end
					end
				end)
				G.pending_detail = nil
				G.dropped = {}
				G.pings = {}
				G.lobby_peers = {}
				G.session_peers = {}
				G.host_peer = nil
				G.host_name = nil
				G.join_room_name = nil
				return unpack(r)
			end
			rawset(smm, "_hb_net_conflict", true)
		end

		-- 3) StateGame / StateMenu 掉人回调：精准记录断线 peer
		for _, cname in ipairs({ "StateGame", "StateMenu" }) do
			local cls = rawget(_G, cname)
			if type(cls) == "table" and type(cls.on_peer_removed_from_session) == "function" and not rawget(cls, "_hb_net_conflict_rm") then
				local orig_rm = cls.on_peer_removed_from_session
				cls.on_peer_removed_from_session = function(self, peer, ...)
					pcall(record_drop, peer)
					return orig_rm(self, peer, ...)
				end
				rawset(cls, "_hb_net_conflict_rm", true)
			end
		end

		-- 4) MenuScreenCampaignMultiplayer：记录正在加入的房间名，并在握手/加入超时时标出冲突对象
		local mp = rawget(_G, "MenuScreenCampaignMultiplayer")
		if type(mp) == "table" and not rawget(mp, "_hb_net_conflict") then
			if type(mp.join_room) == "function" then
				local orig_jr = mp.join_room
				mp.join_room = function(self, addr, room_name, ...)
					G.join_room_name = clean_name(room_name)
					G.dropped = {}
					return orig_jr(self, addr, room_name, ...)
				end
			end
			if type(mp.update_join) == "function" then
				local orig_uj = mp.update_join
				mp.update_join = function(self, dt, ...)
					local prev_state = self.join_state
					local r = { orig_uj(self, dt, ...) }
					pcall(function()
						if is_on() and self.join_state == self.JOIN_STATE_FAILED and prev_state ~= self.JOIN_STATE_FAILED then
							pcall(sample_network)
							local diag = diagnose("network_join_session_denied")
							local text = format_conflict(diag)
							if text and type(self.info_message) == "string" and self.info_message ~= "" then
								self.info_message = self.info_message .. "\n" .. text
								log("join failed detail -> " .. text)
							end
						end
					end)
					return unpack(r)
				end
			end
			rawset(mp, "_hb_net_conflict", true)
		end
	end

	local wm = rawget(_G, "WorldManager")
	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_hb_net_conflict") then
		local orig = wm.update
		local next_poll_t = 0
		wm.update = function(self, ...)
			local t = now_sec()
			if t < next_poll_t then
				return orig(self, ...)
			end
			next_poll_t = t + 0.5
			local r1, r2 = orig(self, ...)
			pcall(hook_classes)
			if is_on() then
				pcall(sample_network)
			end
			return r1, r2
		end
		rawset(wm, "_hb_net_conflict", true)
	end
end
