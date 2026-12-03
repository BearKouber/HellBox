-- [hellbox follow] 联机跟随房主（2026-12-03 用户定：HellBox 房主开什么，其他 HellBox 玩家就跟什么，客机不能自己开关）。
-- 由 build.py 追加到 character_state_machine 末尾，排在 hellbox_alive 后面、用到它的脚本（hellbox_8p / hellbox_room_gate /
-- hellbox_qol / hellbox_dh / camera_link / hellbox_play；以及 character_state_carry 里的 carry_vehicle）前面。
--
-- 工作方式：
--   - 房主把登记表里每一项的当前值编成「HBF1|键=值;键=值」写到 Steam / LAN 房间数据的 hellbox_follow 键里；
--     房主关掉 HellBox 时全部写 0，让客机跟着关。
--   - 客机调用 HellBoxFollow.get(键, 本机值)：
--     当客机、本机 HellBox 开着、且房主发过 hellbox_follow 里这个键时，返回 (房主的值, true)；
--     否则（单机、房主、回放、本机 HellBox 关闭、或房主是原版 / 旧版没发过）返回 (本机值, false)。
--   - 哪些项需要跟随，统一在下面的登记表 REGISTRY 里逐项登记。
-- 注意：本文件拼进 character_state_machine，严禁顶层 return。
do
	local G = HellBoxFollow or {}

	HellBoxFollow = G
	G.KEY = "hellbox_follow"
	G.PREFIX = "HBF1|"
	G.role = G.role or "none"
	G.host_raw = G.host_raw or ""
	G.last_tick = G.last_tick or -100
	G.pub_at = G.pub_at or 0
	G.registry = {}
	G.reg_by_key = {}

	local function now()
		local app = rawget(_G, "Application")

		if type(app) == "table" and type(app.time_since_launch) == "function" then
			return app.time_since_launch()
		end

		return 0
	end

	local function is_replaying()
		local np = rawget(_G, "HellBoxNetPlayState")

		return type(np) == "table" and np.active == true
	end

	local function alive_off()
		local a = rawget(_G, "HellBoxAlive")

		return type(a) == "table" and type(a.off) == "function" and a.off() == true
	end

	local function lobby_now()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) == "table" and lobby.lobby and type(lobby.is_valid) == "function" then
			local ok, valid = pcall(lobby.is_valid, lobby)

			if ok and valid then
				return lobby
			end
		end

		return nil
	end

	local function lobby_api(lobby)
		if type(lobby) ~= "table" then
			return nil
		end

		return (lobby.backend_type == "STEAM" and rawget(_G, "SteamLobby"))
			or (lobby.backend_type == "LAN" and rawget(_G, "LanLobby")) or nil
	end

	local function esc(s)
		return (tostring(s or ""):gsub("[%%;|=\r\n]", function(c)
			return string.format("%%%02X", string.byte(c))
		end))
	end

	local function unesc(s)
		return (tostring(s or ""):gsub("%%(%x%x)", function(h)
			return string.char(tonumber(h, 16))
		end))
	end

	local function opt_bool(k)
		local opts = rawget(_G, "HellBoxOptions")

		return type(opts) == "table" and opts[k] == true
	end

	function G.register(entry)
		if type(entry) ~= "table" or type(entry.key) ~= "string" or entry.key == "" then
			return
		end

		local prev = G.reg_by_key[entry.key]

		if prev then
			for k, v in pairs(entry) do
				prev[k] = v
			end

			return
		end

		G.reg_by_key[entry.key] = entry
		G.registry[#G.registry + 1] = entry
	end

	-- ---------------------------------------------------------------- 跟随房主登记表
	-- 逐项登记：
	--   carry         带箱子上车（Mod 页）
	--   drop          丢支援装备（只跟随开 / 关；按键和先丢哪个由客机自己选）
	--   supply        补给背包自己用（只跟随开 / 关；按键由客机自己选）
	--   dh_hidden     自动定位任务位置（Mod 页）
	--   eight_players 13 人房（多人 / 联机页）
	--   split         分头行动（玩法 / 联机页）
	G.register({
		key = "carry",
		kind = "bool",
		off = false,
		read = function()
			return rawget(_G, "HellBoxCarryOn") ~= false
		end,
	})
	G.register({
		key = "drop",
		kind = "bool",
		off = false,
		read = function()
			return opt_bool("drop")
		end,
	})
	G.register({
		key = "supply",
		kind = "bool",
		off = false,
		read = function()
			return opt_bool("supply")
		end,
	})
	G.register({
		key = "dh_hidden",
		kind = "bool",
		off = false,
		read = function()
			return opt_bool("dh_hidden")
		end,
	})
	G.register({
		key = "eight_players",
		kind = "bool",
		off = false,
		read = function()
			return opt_bool("eight_players")
		end,
	})
	G.register({
		key = "split",
		kind = "bool",
		off = false,
		read = function()
			local play = rawget(_G, "HellBoxPlay")

			if type(play) == "table" and type(play.own_split_on) == "function" then
				return play.own_split_on() == true
			end

			return false
		end,
	})

	function G.encode(values)
		local parts = {}

		for _, entry in ipairs(G.registry) do
			local k = entry.key
			local v = type(values) == "table" and values[k]

			if v == nil then
				v = entry.off
			end

			local s

			if entry.kind == "bool" then
				s = v == true and "1" or "0"
			elseif entry.kind == "num" then
				s = tostring(tonumber(v) or tonumber(entry.off) or 0)
			else
				s = esc(v == nil and "" or v)
			end

			parts[#parts + 1] = k .. "=" .. s
		end

		return G.PREFIX .. table.concat(parts, ";")
	end

	function G.decode(raw)
		if type(raw) ~= "string" or raw:sub(1, #G.PREFIX) ~= G.PREFIX then
			return nil
		end

		local body = raw:sub(#G.PREFIX + 1)
		local out = {}

		for item in body:gmatch("[^;]+") do
			local k, v = item:match("^([%w_]+)=(.*)$")

			if k then
				local entry = G.reg_by_key[k]

				if entry and entry.kind == "bool" then
					out[k] = v == "1" or v == "true"
				elseif entry and entry.kind == "num" then
					out[k] = tonumber(v)
				elseif entry then
					out[k] = unesc(v)
				else
					-- 未来新版房主新增的键照样保留下来，供新调用方直接读
					if v == "1" then
						out[k] = true
					elseif v == "0" then
						out[k] = false
					else
						out[k] = unesc(v)
					end
				end
			end
		end

		return out
	end

	local function collect_host_values()
		local off = alive_off()
		local vals = {}

		for _, entry in ipairs(G.registry) do
			if off then
				vals[entry.key] = entry.off
			else
				local ok, v = pcall(entry.read)

				vals[entry.key] = ok and v or entry.off
			end
		end

		return vals
	end

	function G.refresh()
		G.last_tick = now()

		if is_replaying() then
			return
		end

		local lobby = lobby_now()

		if not lobby then
			G.role = "none"
			G.last_lobby = nil
			G.host_values = nil
			G.host_raw = ""
			G.published = nil
			G.pub_at = 0

			return
		end

		if lobby.lobby ~= G.last_lobby then
			G.last_lobby = lobby.lobby
			G.published = nil
			G.pub_at = 0
			G.host_values = nil
			G.host_raw = ""
		end

		local ok_host, is_host = pcall(lobby.is_host, lobby)

		if not ok_host then
			G.role = "none"
			G.host_values = nil
			G.host_raw = ""

			return
		end

		local api = lobby_api(lobby)

		if is_host then
			G.role = "host"
			G.host_values = nil
			G.host_raw = ""

			local text = G.encode(collect_host_values())
			local t = now()

			if text ~= G.published or t >= (G.pub_at or 0) then
				if type(api) == "table" and type(api.set_data) == "function" then
					pcall(api.set_data, lobby.lobby, G.KEY, text)
				end

				G.published = text
				G.pub_at = t + 30
			end

			return
		end

		G.role = "guest"
		G.published = nil

		if type(api) == "table" and type(api.data) == "function" then
			local ok_d, raw = pcall(api.data, lobby.lobby, G.KEY)

			if ok_d and type(raw) == "string" and raw ~= "" then
				if raw ~= G.host_raw or type(G.host_values) ~= "table" then
					G.host_raw = raw
					G.host_values = G.decode(raw)
				end
			else
				G.host_raw = ""
				G.host_values = nil
			end
		else
			G.host_raw = ""
			G.host_values = nil
		end
	end

	local function ensure_fresh()
		local t = now()

		if t - (G.last_tick or -100) >= 1 then
			pcall(G.refresh)
		end
	end

	function G.is_guest()
		if is_replaying() then
			return false
		end

		ensure_fresh()

		return G.role == "guest"
	end

	function G.has_host(key)
		if is_replaying() or alive_off() then
			return false
		end

		ensure_fresh()

		if G.role ~= "guest" or type(G.host_values) ~= "table" then
			return false
		end

		if key ~= nil then
			return G.host_values[key] ~= nil
		end

		return true
	end

	-- 通用查询接口：当客机且房主发过这个键（且本机 HellBox 开着）时返回 (房主的值, true)；否则返回 (本机值, false)
	function G.get(key, local_val)
		if is_replaying() or alive_off() then
			return local_val, false
		end

		ensure_fresh()

		if G.role == "guest" and type(G.host_values) == "table" and G.host_values[key] ~= nil then
			return G.host_values[key], true
		end

		return local_val, false
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.wrapped then
		local orig = wm.update

		G.wrapped = function(self, dt, ...)
			local t = now()

			if t - (G.last_tick or -100) >= 1 then
				local ok, err = pcall(G.refresh)

				if not ok then
					G.errors = (G.errors or 0) + 1
					G.last_error = tostring(err)

					if rawget(_G, "HellBoxLog") then
						HellBoxLog("hellbox_follow", G.last_error)
					end
				end
			end

			return orig(self, dt, ...)
		end
		wm.update = G.wrapped
	end
end
