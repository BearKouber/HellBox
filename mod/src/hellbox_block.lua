-- [hellbox block] Steam 屏蔽（拉黑）功能（2026-12-03 HellBox 独立实现）。
-- 由 build.py 追加到 character_state_machine 末尾（排在 hellbox_qol 之后）。
-- 两个热切换开关（读 HellBoxOptions，关 HellBox 时由 hellbox_qol 统一归 false 退回原版）：
--   1. block_join       你当房主时，拒绝 Steam 上被你屏蔽（屏蔽所有通信）的玩家加入房间 / 会话。
--   2. block_hide_rooms 公开房间列表里隐藏 Steam 能查到被屏蔽玩家所在的房间；查不到（隐身 / 隐私）的照常显示。
-- 注意：本文件拼进 character_state_machine，严禁顶层 return。
do
	local G = HellBoxBlock or {}

	HellBoxBlock = G
	G.blocked_lobbies = G.blocked_lobbies or {}
	G.lobbies_at = G.lobbies_at or -100
	G.hooked = G.hooked or {}

	local LOBBY_CACHE_S = 3

	local function now()
		local app = rawget(_G, "Application")

		if type(app) == "table" and type(app.time_since_launch) == "function" then
			return app.time_since_launch()
		end

		return 0
	end

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "hellbox_block", tostring(msg))
		end
	end

	local function alive_off()
		local a = rawget(_G, "HellBoxAlive")

		return type(a) == "table" and type(a.off) == "function" and a.off() == true
	end

	local function is_replaying()
		local np = rawget(_G, "HellBoxNetPlayState")

		return type(np) == "table" and np.active == true
	end

	local function opt_on(key)
		if alive_off() or is_replaying() then
			return false
		end

		local opts = rawget(_G, "HellBoxOptions")

		return type(opts) == "table" and opts[key] == true
	end

	local function steam_ready()
		return rawget(_G, "IS_STEAM") == true and type(rawget(_G, "Friends")) == "table"
	end

	local function norm_id(v)
		if type(v) ~= "string" or v == "" or #v > 32 then
			return nil
		end

		if not v:match("^[0-9a-fA-F]+$") then
			return nil
		end

		local trimmed = v:lower():gsub("^0+", "")

		return trimmed ~= "" and trimmed or nil
	end

	local function block_flags()
		local fr = rawget(_G, "Friends")

		if type(fr) ~= "table" then
			return {}
		end

		local out, seen = {}, {}

		for _, name in ipairs({ "BLOCKED", "IGNORED", "IGNORED_FRIEND" }) do
			local f = fr[name]

			if type(f) == "number" and not seen[f] then
				seen[f] = true
				out[#out + 1] = f
			end
		end

		return out
	end

	local function is_peer_blocked(peer)
		if not steam_ready() or not norm_id(peer) then
			return false
		end

		local fr = rawget(_G, "Friends")

		if type(fr.relationship) ~= "function" then
			return false
		end

		local ok, rel = pcall(fr.relationship, peer)

		if not ok or type(rel) ~= "number" then
			return false
		end

		for _, flag in ipairs(block_flags()) do
			if rel == flag then
				return true
			end
		end

		return false
	end

	local function is_steam_host()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or type(lobby.is_host) ~= "function" then
			return false
		end

		local ok, host = pcall(lobby.is_host, lobby)

		return ok and host == true
	end

	local function refresh_blocked_lobbies(force)
		local t = now()

		if not force and t - (G.lobbies_at or -100) < LOBBY_CACHE_S then
			return G.blocked_lobbies
		end

		G.lobbies_at = t

		local result = {}

		if not steam_ready() then
			G.blocked_lobbies = result

			return result
		end

		local fr = rawget(_G, "Friends")
		local st = rawget(_G, "Steam")

		if type(fr.num_friends) ~= "function" or type(fr.id) ~= "function"
			or type(fr.playing_game) ~= "function" or type(st) ~= "table" or type(st.app_id) ~= "function" then
			G.blocked_lobbies = result

			return result
		end

		local flags = block_flags()

		if #flags == 0 then
			G.blocked_lobbies = result

			return result
		end

		local ok_app, app_id = pcall(st.app_id)

		if not ok_app or not app_id then
			G.blocked_lobbies = result

			return result
		end

		-- 注意：Friends.num_friends(flag) 会切换引擎内部好友缓冲区筛选条件，查询结束后必须无参调用 Friends.num_friends() 还原！
		local peers = {}
		local ok_scan, scan_err = pcall(function()
			for _, flag in ipairs(flags) do
				local count = fr.num_friends(flag)

				if type(count) == "number" and count > 0 and count <= 10000 then
					for i = 1, count do
						local pid = fr.id(i)

						if type(pid) == "string" and norm_id(pid) then
							peers[pid] = true
						end
					end
				end
			end
		end)

		pcall(fr.num_friends)

		if ok_scan then
			for pid in pairs(peers) do
				local ok_pg, info = pcall(fr.playing_game, pid)

				if ok_pg and type(info) == "table" and info.app_id == app_id then
					local lid = norm_id(info.lobby)

					if lid then
						result[lid] = true
					end
				end
			end
		else
			log("scan blocked rooms failed: " .. tostring(scan_err))
		end

		G.blocked_lobbies = result

		return result
	end

	local JOIN_HOOKS = {
		{ "StateMenu", "rpc_on_join_request", "rpc_on_join_denied", "network_join_denied" },
		{ "StateMenu", "rpc_on_join_session_request", "rpc_on_join_session_denied", "network_join_session_denied" },
		{ "StateMissionStart", "rpc_on_join_request", "rpc_on_join_denied", "network_join_denied" },
		{ "StateMissionStart", "rpc_on_join_session_request", "rpc_on_join_session_denied", "network_join_session_denied" },
		{ "StateGame", "rpc_on_join_request", "rpc_on_join_denied", "network_join_denied" },
		{ "StateGame", "rpc_on_join_session_request", "rpc_on_join_session_denied", "network_join_session_denied" },
		{ "StateMissionEnd", "rpc_on_join_session_request", "rpc_on_join_session_denied", "network_join_session_denied" },
	}

	local function install_join_hooks()
		local all_ok = true

		for _, spec in ipairs(JOIN_HOOKS) do
			local cls_name, fn_name, deny_rpc, deny_reason = spec[1], spec[2], spec[3], spec[4]
			local tag = cls_name .. "." .. fn_name
			local cls = rawget(_G, cls_name)

			if type(cls) == "table" and type(cls[fn_name]) == "function" then
				if not G.hooked[tag] then
					local orig = cls[fn_name]

					cls[fn_name] = function(self, peer, ...)
						if opt_on("block_join") and is_steam_host() and is_peer_blocked(peer) then
							local router = type(self) == "table" and self.network_router or nil

							if type(router) == "table" and type(router.transmit_to) == "function" then
								pcall(router.transmit_to, router, peer, deny_rpc, deny_reason)
							end

							log(string.format("denied blocked peer %s on %s", tostring(peer), tag))

							return
						end

						return orig(self, peer, ...)
					end
					G.hooked[tag] = true
				end
			else
				all_ok = false
			end
		end

		return all_ok
	end

	local function remove_room_by_addr(rooms, lid)
		if type(rooms) ~= "table" or not lid then
			return
		end

		for i = #rooms, 1, -1 do
			local r = rooms[i]

			if type(r) == "table" and norm_id(r.address) == lid then
				table.remove(rooms, i)
			end
		end
	end

	local function install_room_filter()
		local cls = rawget(_G, "MenuScreenCampaignMultiplayer")

		if type(cls) ~= "table" or type(cls.add_room) ~= "function" then
			return false
		end

		if not G.hooked.add_room then
			local orig = cls.add_room

			cls.add_room = function(self, room, ...)
				if opt_on("block_hide_rooms") and type(self) == "table"
					and type(self.filter) == "table" and self.filter.name == "public"
					and type(room) == "table" then
					local lid = norm_id(room.address)

					if lid then
						local map = refresh_blocked_lobbies(false)

						if map[lid] then
							remove_room_by_addr(self.displayable_rooms, lid)

							return
						end
					end
				end

				return orig(self, room, ...)
			end
			G.hooked.add_room = true
		end

		return true
	end

	local function install_all()
		local j_ok = install_join_hooks()
		local r_ok = install_room_filter()

		G.all_installed = j_ok and r_ok

		return G.all_installed
	end

	G.is_peer_blocked = is_peer_blocked
	G.refresh_blocked_lobbies = refresh_blocked_lobbies
	G.install = install_all

	if not install_all() then
		local wm = rawget(_G, "WorldManager")

		if type(wm) == "table" and type(wm.update) == "function" and not G.wm_hooked then
			G.wm_hooked = true

			local orig = wm.update
			local next_try = -1

			wm.update = function(self, dt, ...)
				if not G.all_installed then
					local t = now()

					if t >= next_try then
						next_try = t + 1
						pcall(install_all)
					end
				end

				return orig(self, dt, ...)
			end
		end
	end
end
