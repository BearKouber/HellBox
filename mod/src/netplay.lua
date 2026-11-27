-- =============================================================================
-- HellBox NetPlay — HD1 原版回放端（"假装房主，游戏当队友"）
-- 读取任务 C 录制的 .nrec (v1) 二进制文件，通过纯 Lua VirtualGameSession 与
-- 原版 network_router.receiver 驱动 slave/predictor 渲染，支持进度条前后跳转。
-- 未放置 %APPDATA%\Arrowhead\Helldivers\hellbox\netplay.txt 时完全休眠。
-- =============================================================================

if _G._HELLBOX_NETPLAY_LOADED then
	return
end
_G._HELLBOX_NETPLAY_LOADED = true

do
	local raw_type = rawget(_G, "ORIGINAL_TYPE") or type
	local sbyte = string.byte
	local ssub = string.sub
	local schar = string.char
	local sfind = string.find
	local sformat = string.format
	local sgsub = string.gsub
	local smatch = string.match
	local floor = math.floor
	local ceil = math.ceil
	local abs = math.abs
	local ldexp = math.ldexp
	local mmin = math.min
	local mmax = math.max
	local tconcat = table.concat
	local tsort = table.sort
	local tinsert = table.insert
	local pairs = pairs
	local ipairs = ipairs
	local next = next
	local pcall = pcall
	local tostring = tostring
	local tonumber = tonumber
	local unpack_fn = unpack or table.unpack

	-- =========================================================================
	-- 配置与常量（均标明【源码】或【暂定】）
	-- =========================================================================
	local CFG = {
		FORMAT_VERSION = 1, -- 【源码】C-netrec/delivery/format.md
		INVALID_GO_ID = 65535, -- 【源码】foundation/lua/util/network_util.lua:1
		CHUNK_BYTES = 65536, -- 【暂定】64KB 分块读取缓冲，避免 jit.off() 下一次载入巨表
		TRIGGER_POLL_INTERVAL = 0.5, -- 【暂定】飞船大厅轮询 netplay.txt 间隔（秒）
		CMD_POLL_INTERVAL = 1.0, -- 【暂定】局内轮询 netplay-cmd.txt 间隔（秒）
		MAX_FRAME_DT = 0.1, -- 【暂定】单帧推进时钟上限（秒），防加载卡顿跳秒
		MAX_RECORDS_PER_FRAME = 8000, -- 【暂定】单帧最多消费记录条数，防高倍速卡死
		MISSION_START_MAX_WAIT = 1.5, -- 【暂定】加载界面资源就绪后的最长等待秒数
		FADE_IN_DURATION = 0.5, -- 【暂定】观战首帧淡入时间（秒）
		HIDE_Z = -500, -- 【暂定】关卡实体"藏不删"移出视野的地下 Z 坐标
		CAMERA_DEFAULT_Z = 20, -- 【源码】lua__states__state_game.lua:2233 (IS_PSVITA and 12 or 20)
		CAMERA_VITA_Z = 12, -- 【源码】lua__states__state_game.lua:2233
		SPEED_STEPS = { 0.25, 0.5, 1.0, 2.0, 4.0 }, -- 【暂定】倍速档位
		SPEED_DEFAULT_IDX = 3, -- 【暂定】默认 1.0x
		SPEED_MIN = 0.1, -- 【暂定】命令文件允许的最低倍速
		SPEED_MAX = 8.0, -- 【暂定】命令文件允许的最高倍速
		SEEK_STEP_SMALL_MS = 10000, -- 【暂定】小键盘 4/6 前后跳 10 秒
		SEEK_STEP_LARGE_MS = 60000, -- 【暂定】小键盘 1/3 前后跳 60 秒
		WRECK_RECOVERY_MODE = "clone", -- 【暂定】"clone" 尝试克隆恢复残骸（失败自动降级），"keep_intact" 屏蔽残骸流事件保持完好
		MENU_STATE_INVALID = 0, -- 【源码】lua__states__state_menu.lua:139
		MENU_STATE_HOST_IN_CAMPAIGN = 6, -- 【源码】lua__states__state_menu.lua:145
		HUD_LAYER = 950, -- 【暂定】角落回放条图层（高于 FadeManager 900，暂停/淡出仍可见）
	}

	local REC = {
		DICT_ADD = 0x01, -- 【源码】C-netrec/delivery/format.md
		FRAME = 0x02,
		GO_CREATE = 0x03,
		GO_UPDATE = 0x04,
		GO_DESTROY = 0x05,
		GO_MIGRATE = 0x06,
		RPC = 0x07,
		KEYFRAME = 0x08,
		PLAYER_META = 0x09,
		FOOTER = 0xFF,
	}

	local VTYPE = {
		NIL = 0x00, -- 【源码】C-netrec/delivery/format.md
		FALSE = 0x01,
		TRUE = 0x02,
		INT = 0x03,
		UINT32 = 0x04,
		F32 = 0x05,
		F64 = 0x06,
		STR = 0x07,
		VEC3 = 0x08,
		QUAT = 0x09,
		VEC2 = 0x0A,
		ARRAY = 0x0B,
		INLINE_STR = 0x0C,
		GOID = 0x0D,
	}

	-- =========================================================================
	-- 全量 128 条 RPC 分类表（对照 lua__generated__network_messages.lua）
	--   "state"           : 状态类，正常播分发，Seek 快进区间内追踪并在结束时补发
	--   "state_live_only" : 信息型状态类，正常播分发，Seek 快进区间跳过防刷屏
	--   "mission_done"    : 任务结束信号，截获以展示结果但不踢去结算页
	--   "oneshot"         : 一次性特效/音效/动作，正常播分发，Seek 快进区间跳过
	--   "block"           : 握手/仅房主仲裁/存档副作用/飞船专用，全程屏蔽
	-- =========================================================================
	local RPC_CLASS = {
		-- A1: 状态类（关键帧 Section 2 覆盖 + 快进覆写，12 条）
		rpc_stratagem_info = "state",
		rpc_grenade_info = "state",
		rpc_on_mission_state_changed = "state",
		rpc_animation_state = "state",
		rpc_extraction_countdown = "state",
		rpc_update_objectve = "state",
		rpc_update_autodrop_time_left = "state",
		rpc_patrol_positions = "state",
		rpc_sync_deleted_level_entity = "state",
		rpc_sync_found_hidden_objectives = "state",
		rpc_set_time_elapsed = "state",
		rpc_on_spawn_position_info = "state",

		-- A2: 状态类（快进区间按目标合并/抵消追踪，16 条）
		rpc_on_enter_seat = "state",
		rpc_on_exit_seat = "state",
		rpc_set_seat_locked = "state",
		rpc_firearm_new_owner_unit = "state",
		rpc_melee_new_owner_unit = "state",
		rpc_stationary_new_controller_unit = "state",
		rpc_make_lz = "state",
		rpc_on_add_group_members = "state",
		rpc_stratagems_disabled_area_changed = "state",
		rpc_shield_wall_create = "state",
		rpc_shield_wall_destroy = "state",
		rpc_arm_explosive = "state",
		rpc_close_hellpod = "state",
		rpc_reset_beacon = "state",
		rpc_on_boss_activated = "state",
		rpc_on_patrol_info = "state",

		-- A3: 任务完成/失败特殊截获（1 条）
		rpc_on_mission_done = "mission_done",

		-- A4: 信息型状态类（仅正常播分发，Seek 跳过防刷屏，3 条）
		rpc_add_to_stat = "state_live_only",
		rpc_on_respawn = "state_live_only",
		rpc_text_chat = "state_live_only",

		-- B: 一次性表现/特效/音效/动画事件类（52 条）
		rpc_activate_stratagem = "oneshot",
		rpc_ammo_backpack_used = "oneshot",
		rpc_animation_event = "oneshot",
		rpc_arcweapon_hits = "oneshot",
		rpc_arcweapon_shotgun_blast = "oneshot",
		rpc_artillery = "oneshot",
		rpc_artillery_incoming = "oneshot",
		rpc_autospawn_ammo = "oneshot",
		rpc_character_communication_event = "oneshot",
		rpc_enemy_shoot_event = "oneshot",
		rpc_enemy_shoot_single = "oneshot",
		rpc_enemy_stop_shoot_event = "oneshot",
		rpc_extract_avatar_enter = "oneshot",
		rpc_firearm_fire_single = "oneshot",
		rpc_firearm_reload = "oneshot",
		rpc_firearm_reload_abort = "oneshot",
		rpc_firearm_reload_assisted_done = "oneshot",
		rpc_flow_event = "oneshot",
		rpc_flow_event_synced = "oneshot",
		rpc_give_ammunition = "oneshot",
		rpc_give_backpack = "oneshot",
		rpc_give_stratagem = "oneshot",
		rpc_give_weapon = "oneshot",
		rpc_launcher_turret_fire_single = "oneshot",
		rpc_melee = "oneshot",
		rpc_melee_special = "oneshot",
		rpc_on_encounter_alarm = "oneshot",
		rpc_on_encounter_started = "oneshot",
		rpc_on_enter_dialogue = "oneshot",
		rpc_on_exit_dialogue = "oneshot",
		rpc_on_exit_interact = "oneshot",
		rpc_on_exit_seat_blocked = "oneshot",
		rpc_on_fallthrough = "oneshot",
		rpc_on_fast_forward_dialogue = "oneshot",
		rpc_on_force_dialogue_chain = "oneshot",
		rpc_on_force_dialogue_chain_autostart = "oneshot",
		rpc_on_interact_acknowledge = "oneshot",
		rpc_on_interact_with_menu_screen = "oneshot",
		rpc_on_next_dialogue = "oneshot",
		rpc_on_patrol_alert = "oneshot",
		rpc_on_player_joining_info = "oneshot",
		rpc_on_player_leaving_info = "oneshot",
		rpc_on_shuttle_kill_tank = "oneshot",
		rpc_pattern_shoot_event = "oneshot",
		rpc_pattern_stop_shoot_event = "oneshot",
		rpc_player_revive_request = "oneshot",
		rpc_spawn_strike = "oneshot",
		rpc_spawn_strike_position = "oneshot",
		rpc_teleport_shield_in = "oneshot",
		rpc_teleport_shield_out = "oneshot",
		rpc_tesla_tower_shoot = "oneshot",
		rpc_turret_fire_single = "oneshot",

		-- C1: 仅房主仲裁/客户端请求/握手（19 条）
		rpc_add_local_player_request = "block",
		rpc_add_local_player_accepted = "block",
		rpc_add_status_request = "block",
		rpc_despawn_enemy_unit = "block",
		rpc_heal_request = "block",
		rpc_migrate_game_object = "block",
		rpc_on_client_killed_enemy = "block",
		rpc_on_damage_request = "block",
		rpc_on_game_object_sync_received = "block",
		rpc_on_interact = "block",
		rpc_on_request_session_status = "block",
		rpc_on_session_status = "block",
		rpc_on_want_to_exit_seat = "block",
		rpc_request_extraction_countdown = "block",
		rpc_request_grenade_info = "block",
		rpc_request_stratagem_info = "block",
		rpc_set_hitpoints_request = "block",
		rpc_set_shieldpoints_request = "block",
		rpc_spawn_enemy_unit_request = "block",

		-- C2: 存档/在线状态/语音/踢人副作用（4 条）
		rpc_join_voice_room = "block",
		rpc_on_kicked = "block",
		rpc_on_lobby_data_changed = "block",
		rpc_on_standing_change = "block",

		-- C3: 飞船大厅/选关/结算专用（21 条）
		rpc_on_campaign_event = "block",
		rpc_on_galcamp_planet_info = "block",
		rpc_on_host_galcamp_selection = "block",
		rpc_on_host_info = "block",
		rpc_on_join_accepted = "block",
		rpc_on_join_denied = "block",
		rpc_on_join_request = "block",
		rpc_on_join_session_denied = "block",
		rpc_on_join_session_request = "block",
		rpc_on_menu_state_changed = "block",
		rpc_on_mission_end_done = "block",
		rpc_on_mission_info = "block",
		rpc_on_mission_loaded = "block",
		rpc_on_mission_selected = "block",
		rpc_on_mission_start = "block",
		rpc_on_mission_suggested = "block",
		rpc_on_mission_suggestion = "block",
		rpc_on_request_event_mission_info = "block",
		rpc_on_request_galcamp_info = "block",
		rpc_on_request_mission_info = "block",
		rpc_on_request_mission_loaded = "block",
	}

	local function classify_rpc(name)
		return RPC_CLASS[name] or "oneshot"
	end

	-- =========================================================================
	-- 第一部分：纯 Lua 核心层（零引擎 API 依赖，可直接用 luajit.exe 离线自检）
	-- =========================================================================

	-- 影值深拷贝（绝不保存 Bitsquid 临时 userdata）
	local function clone_shadow(v)
		local tv = raw_type(v)
		if tv ~= "table" then
			return v
		end
		local nt = v._nt
		if nt == "v3" then
			return { _nt = "v3", x = v.x, y = v.y, z = v.z }
		elseif nt == "q" then
			return { _nt = "q", x = v.x, y = v.y, z = v.z, w = v.w }
		elseif nt == "v2" then
			return { _nt = "v2", x = v.x, y = v.y }
		end
		local out = {}
		for i = 1, #v do
			out[i] = clone_shadow(v[i])
		end
		return out
	end

	local function clone_fields(fields)
		local out = {}
		for k, v in pairs(fields) do
			out[k] = clone_shadow(v)
		end
		return out
	end

	local function shadow_equal(a, b)
		if a == b then
			return true
		end
		local ta, tb = raw_type(a), raw_type(b)
		if ta ~= tb then
			return false
		end
		if ta == "number" then
			if a ~= a and b ~= b then
				return true
			end
			return false
		end
		if ta ~= "table" then
			return false
		end
		if a._nt ~= b._nt then
			return false
		end
		if a._nt == "v3" then
			return a.x == b.x and a.y == b.y and a.z == b.z
		elseif a._nt == "q" then
			return a.x == b.x and a.y == b.y and a.z == b.z and a.w == b.w
		elseif a._nt == "v2" then
			return a.x == b.x and a.y == b.y
		end
		if #a ~= #b then
			return false
		end
		for i = 1, #a do
			if not shadow_equal(a[i], b[i]) then
				return false
			end
		end
		return true
	end

	-- IEEE-754 小端浮点解码（纯 Lua，兼容无 FFI 环境）
	local function decode_f32le(b1, b2, b3, b4)
		local sign = (b4 >= 128) and -1 or 1
		local exp = (b4 % 128) * 2 + floor(b3 / 128)
		local mant = (b3 % 128) * 65536 + b2 * 256 + b1
		if exp == 0 then
			if mant == 0 then
				return sign == -1 and -0.0 or 0.0
			end
			return sign * ldexp(mant, -149)
		elseif exp == 255 then
			if mant == 0 then
				return sign * math.huge
			end
			return 0 / 0
		end
		return sign * ldexp(mant + 8388608, exp - 150)
	end

	local function decode_f64le(b1, b2, b3, b4, b5, b6, b7, b8)
		local sign = (b8 >= 128) and -1 or 1
		local exp = (b8 % 128) * 16 + floor(b7 / 16)
		local mant = ((((((b7 % 16) * 256 + b6) * 256 + b5) * 256 + b4) * 256 + b3) * 256 + b2) * 256 + b1
		if exp == 0 then
			if mant == 0 then
				return sign == -1 and -0.0 or 0.0
			end
			return sign * ldexp(mant, -1074)
		elseif exp == 2047 then
			if mant == 0 then
				return sign * math.huge
			end
			return 0 / 0
		end
		return sign * ldexp(mant + 4503599627370496, exp - 1075)
	end

	-- -------------------------------------------------------------------------
	-- 分块二进制阅读器（NrecStream）
	-- 支持文件句柄（64KB 分块）或内存字节串，支持 O(1) seek
	-- -------------------------------------------------------------------------
	local NrecStream = {}
	NrecStream.__index = NrecStream

	function NrecStream.from_file(path)
		local fh, err = io.open(path, "rb")
		if not fh then
			return nil, "无法打开文件: " .. tostring(err)
		end
		local size = fh:seek("end")
		fh:seek("set", 0)
		return setmetatable({
			fh = fh,
			size = size or 0,
			buf = "",
			buf_len = 0,
			pos = 1, -- 1-based 当前在 buf 中的位置
			buf_start = 0, -- buf[1] 对应的文件绝对偏移
			eof_hit = false,
		}, NrecStream)
	end

	function NrecStream.from_string(data)
		return setmetatable({
			fh = nil,
			size = #data,
			buf = data,
			buf_len = #data,
			pos = 1,
			buf_start = 0,
			eof_hit = true,
		}, NrecStream)
	end

	function NrecStream:close()
		if self.fh then
			pcall(self.fh.close, self.fh)
			self.fh = nil
		end
	end

	function NrecStream:tell()
		return self.buf_start + (self.pos - 1)
	end

	function NrecStream:seek(offset)
		if offset < 0 then offset = 0 end
		if offset > self.size then offset = self.size end
		-- 若目标偏移已在当前块内，直接移动游标，免磁盘 I/O
		if offset >= self.buf_start and offset <= self.buf_start + self.buf_len then
			self.pos = (offset - self.buf_start) + 1
			return true
		end
		if not self.fh then
			self.pos = offset + 1
			return true
		end
		local ok, err = self.fh:seek("set", offset)
		if not ok then
			return nil, err
		end
		self.buf = ""
		self.buf_len = 0
		self.pos = 1
		self.buf_start = offset
		self.eof_hit = false
		return true
	end

	function NrecStream:ensure(need)
		local avail = self.buf_len - self.pos + 1
		if avail >= need then
			return true
		end
		if not self.fh or self.eof_hit then
			return false
		end
		local tail = avail > 0 and ssub(self.buf, self.pos) or ""
		local new_start = self.buf_start + (self.pos - 1)
		local to_read = CFG.CHUNK_BYTES
		if need - avail > to_read then
			to_read = need - avail
		end
		local chunk = self.fh:read(to_read)
		if not chunk or #chunk == 0 then
			self.eof_hit = true
			self.buf = tail
			self.buf_len = #tail
			self.pos = 1
			self.buf_start = new_start
			return self.buf_len >= need
		end
		if #chunk < to_read then
			self.eof_hit = true
		end
		self.buf = tail .. chunk
		self.buf_len = #self.buf
		self.pos = 1
		self.buf_start = new_start
		return self.buf_len >= need
	end

	function NrecStream:skip(n)
		if n <= 0 then return true end
		local avail = self.buf_len - self.pos + 1
		if avail >= n then
			self.pos = self.pos + n
			return true
		end
		return self:seek(self:tell() + n)
	end

	function NrecStream:read_bytes(n)
		if n == 0 then return "" end
		if not self:ensure(n) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + n
		return ssub(self.buf, p, p + n - 1)
	end

	function NrecStream:read_u8()
		if not self:ensure(1) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 1
		return sbyte(self.buf, p)
	end

	function NrecStream:read_u16le()
		if not self:ensure(2) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 2
		local b1, b2 = sbyte(self.buf, p, p + 1)
		return b1 + b2 * 256
	end

	function NrecStream:read_u32le()
		if not self:ensure(4) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 4
		local b1, b2, b3, b4 = sbyte(self.buf, p, p + 3)
		return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	end

	function NrecStream:read_u64le()
		if not self:ensure(8) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 8
		local b1, b2, b3, b4, b5, b6, b7, b8 = sbyte(self.buf, p, p + 7)
		local lo = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
		local hi = b5 + b6 * 256 + b7 * 65536 + b8 * 16777216
		return lo + hi * 4294967296
	end

	function NrecStream:read_f32le()
		if not self:ensure(4) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 4
		local b1, b2, b3, b4 = sbyte(self.buf, p, p + 3)
		return decode_f32le(b1, b2, b3, b4)
	end

	function NrecStream:read_f64le()
		if not self:ensure(8) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 8
		local b1, b2, b3, b4, b5, b6, b7, b8 = sbyte(self.buf, p, p + 7)
		return decode_f64le(b1, b2, b3, b4, b5, b6, b7, b8)
	end

	function NrecStream:read_uvarint()
		local res = 0
		local mult = 1
		for _ = 1, 10 do
			local b = self:read_u8()
			if not b then
				return nil, "unexpected EOF in uvarint"
			end
			if b < 128 then
				return res + b * mult
			end
			res = res + (b - 128) * mult
			mult = mult * 128
		end
		return nil, "uvarint overflow"
	end

	function NrecStream:read_svarint()
		local u, err = self:read_uvarint()
		if not u then
			return nil, err
		end
		if u % 2 == 0 then
			return u / 2
		end
		return -((u + 1) / 2)
	end

	function NrecStream:read_raw_str()
		local n, err = self:read_uvarint()
		if not n then
			return nil, err
		end
		return self:read_bytes(n)
	end

	function NrecStream:read_str_id(dict)
		local sid, err = self:read_uvarint()
		if not sid then
			return nil, err
		end
		if sid == 0 then
			return ""
		end
		return dict[sid] or ""
	end

	function NrecStream:read_value(dict)
		local vt, err = self:read_u8()
		if not vt then
			return nil, err
		end
		if vt == VTYPE.NIL then
			return nil, nil
		elseif vt == VTYPE.FALSE then
			return false, nil
		elseif vt == VTYPE.TRUE then
			return true, nil
		elseif vt == VTYPE.INT then
			return self:read_svarint()
		elseif vt == VTYPE.UINT32 or vt == VTYPE.GOID then
			return self:read_uvarint()
		elseif vt == VTYPE.F32 then
			return self:read_f32le()
		elseif vt == VTYPE.F64 then
			return self:read_f64le()
		elseif vt == VTYPE.STR then
			return self:read_str_id(dict)
		elseif vt == VTYPE.INLINE_STR then
			return self:read_raw_str()
		elseif vt == VTYPE.VEC3 then
			local x, e1 = self:read_f32le()
			if not x then return nil, e1 end
			local y, e2 = self:read_f32le()
			if not y then return nil, e2 end
			local z, e3 = self:read_f32le()
			if not z then return nil, e3 end
			return { _nt = "v3", x = x, y = y, z = z }, nil
		elseif vt == VTYPE.QUAT then
			local x, e1 = self:read_f32le()
			if not x then return nil, e1 end
			local y, e2 = self:read_f32le()
			if not y then return nil, e2 end
			local z, e3 = self:read_f32le()
			if not z then return nil, e3 end
			local w, e4 = self:read_f32le()
			if not w then return nil, e4 end
			return { _nt = "q", x = x, y = y, z = z, w = w }, nil
		elseif vt == VTYPE.VEC2 then
			local x, e1 = self:read_f32le()
			if not x then return nil, e1 end
			local y, e2 = self:read_f32le()
			if not y then return nil, e2 end
			return { _nt = "v2", x = x, y = y }, nil
		elseif vt == VTYPE.ARRAY then
			local cnt, ec = self:read_uvarint()
			if not cnt then return nil, ec end
			local arr = {}
			for i = 1, cnt do
				local elem, ee = self:read_value(dict)
				if ee then return nil, ee end
				arr[i] = elem
			end
			return arr, nil
		end
		return nil, "unknown vtype: " .. tostring(vt)
	end

	-- -------------------------------------------------------------------------
	-- .nrec 文件解析器（NrecFile）：Header + Footer / 残档扫描 + 记录与关键帧解码
	-- -------------------------------------------------------------------------
	local NrecFile = {}
	NrecFile.__index = NrecFile

	local function parse_header(stream)
		stream:seek(0)
		local magic, err = stream:read_bytes(4)
		if not magic or magic ~= "NREC" then
			return nil, "无效魔数（非 .nrec 文件）: " .. tostring(magic or err)
		end
		local version = stream:read_u16le()
		local flags = stream:read_u16le()
		if version ~= CFG.FORMAT_VERSION then
			return nil, "不支持的 .nrec 版本: " .. tostring(version)
		end
		local body_len = stream:read_u32le()
		if not body_len then
			return nil, "文件头截断"
		end
		local body_start = stream:tell()
		local body_end = body_start + body_len

		local hdr = {}
		hdr.version = version
		hdr.flags = flags
		hdr.recorded_unix_time = stream:read_u32le()
		hdr.base_game_time = stream:read_f64le()
		hdr.sample_interval_ms = stream:read_u16le()
		hdr.keyframe_interval_ms = stream:read_u32le()
		hdr.mission_seed = stream:read_u32le()
		hdr.provinggrounds_seed = stream:read_u32le()
		hdr.planet_region = stream:read_u16le()
		hdr.planet_reward = stream:read_u32le()
		local hflags = stream:read_u8() or 0
		hdr.header_flags = hflags
		hdr.is_training = (hflags % 2) >= 1
		hdr.is_last_mission = (floor(hflags / 2) % 2) >= 1
		hdr.is_server = (floor(hflags / 4) % 2) >= 1
		hdr.hotjoined_game = (floor(hflags / 8) % 2) >= 1
		hdr.planet_name = stream:read_raw_str() or ""
		hdr.game_id = stream:read_raw_str() or ""
		hdr.local_peer_id = stream:read_raw_str() or ""
		hdr.host_peer_id = stream:read_raw_str() or ""
		hdr.build_game_rev = stream:read_raw_str() or ""
		hdr.build_game_hash = stream:read_raw_str() or ""
		hdr.build_engine_hash = stream:read_raw_str() or ""
		hdr.platform = stream:read_raw_str() or "win32"

		local init_cnt = stream:read_u8() or 0
		local init_players = {}
		for i = 1, init_cnt do
			local slot_index = stream:read_u8() or i
			local pflags = stream:read_u8() or 0
			local xp = stream:read_u32le() or 0
			local name = stream:read_raw_str() or ""
			local peer_id = stream:read_raw_str() or ""
			local platform = stream:read_raw_str() or ""
			init_players[i] = {
				slot_index = slot_index,
				player_flags = pflags,
				using_random_loadout = (pflags % 2) >= 1,
				owned = (floor(pflags / 2) % 2) >= 1,
				xp = xp,
				name = name,
				peer_id = peer_id,
				platform = platform,
			}
		end
		hdr.initial_players = init_players

		stream:seek(body_end)
		return hdr, body_end
	end

	local function parse_footer_at(stream, footer_offset)
		local ok, err = stream:seek(footer_offset)
		if not ok then return nil, err end
		local rtype = stream:read_u8()
		if rtype ~= REC.FOOTER then
			return nil, "Footer 记录类型不符: " .. tostring(rtype)
		end
		local plen = stream:read_uvarint()
		if not plen then return nil, "Footer 长度截断" end

		local ft = {}
		ft.total_frames = stream:read_u32le() or 0
		ft.duration_ms = stream:read_u32le() or 0
		ft.body_bytes = stream:read_u64le() or 0

		local cnt_names = {
			"dict_add", "frame", "go_create", "go_update",
			"go_destroy", "go_migrate", "rpc", "keyframe", "player_meta",
		}
		ft.counts = {}
		for i = 1, 9 do
			ft.counts[cnt_names[i]] = stream:read_u32le() or 0
		end
		ft.perf = {
			measured_frames = stream:read_u32le() or 0,
			total_ms = stream:read_f64le() or 0,
			avg_ms = stream:read_f32le() or 0,
			max_ms = stream:read_f32le() or 0,
			flushes = stream:read_u32le() or 0,
		}
		ft.end_reason = stream:read_raw_str() or ""

		local roster_cnt = stream:read_u8() or 0
		ft.roster = {}
		for i = 1, roster_cnt do
			local slot_index = stream:read_u8() or i
			local pflags = stream:read_u8() or 0
			local xp = stream:read_u32le() or 0
			local owner_peer = stream:read_raw_str() or ""
			local name = stream:read_raw_str() or ""
			local platform = stream:read_raw_str() or ""
			ft.roster[i] = {
				slot_index = slot_index,
				player_flags = pflags,
				using_random_loadout = (pflags % 2) >= 1,
				owned = (floor(pflags / 2) % 2) >= 1,
				xp = xp,
				peer_id = owner_peer,
				owner_peer = owner_peer,
				name = name,
				platform = platform,
			}
		end

		local kf_cnt = stream:read_u32le() or 0
		ft.kf_index = {}
		for i = 1, kf_cnt do
			local kidx = stream:read_u32le() or (i - 1)
			local t_ms = stream:read_u32le() or 0
			local frame = stream:read_u32le() or 0
			local foff = stream:read_u64le() or 0
			ft.kf_index[i] = {
				kf_index = kidx,
				t_ms = t_ms,
				frame = frame,
				file_offset = foff,
			}
		end

		local dict_cnt = stream:read_u32le() or 0
		ft.dict = {}
		for i = 1, dict_cnt do
			ft.dict[i] = stream:read_raw_str() or ""
		end
		return ft
	end

	-- 崩溃残档（无 NEND 尾标记）流式扫描恢复字典、关键帧索引、花名册与时长
	local function scan_truncated_body(stream, body_start, initial_players)
		stream:seek(body_start)
		local dict = {}
		local kf_index = {}
		local roster_by_slot = {}
		if initial_players then
			for i = 1, #initial_players do
				local p = initial_players[i]
				roster_by_slot[p.slot_index] = {
					slot_index = p.slot_index,
					player_flags = p.player_flags,
					using_random_loadout = p.using_random_loadout,
					owned = p.owned,
					xp = p.xp,
					peer_id = p.peer_id,
					owner_peer = p.peer_id,
					name = p.name,
					platform = p.platform,
				}
			end
		end
		local duration_ms = 0
		local total_frames = 0
		local last_valid_end = body_start

		while stream:tell() < stream.size do
			local rec_off = stream:tell()
			local rtype = stream:read_u8()
			if not rtype then break end
			local plen = stream:read_uvarint()
			if not plen then break end
			local payload_start = stream:tell()
			local payload_end = payload_start + plen
			if payload_end > stream.size then
				-- 最后一条记录在崩溃时被截断，安全丢弃
				break
			end
			if rtype == REC.FOOTER then
				last_valid_end = rec_off
				break
			elseif rtype == REC.DICT_ADD then
				local sid = stream:read_uvarint()
				local txt = stream:read_raw_str()
				if sid and txt then
					dict[sid] = txt
				end
			elseif rtype == REC.FRAME then
				local t_ms = stream:read_uvarint()
				local frame = stream:read_uvarint()
				if t_ms and t_ms > duration_ms then
					duration_ms = t_ms
				end
				if frame and frame > total_frames then
					total_frames = frame
				end
			elseif rtype == REC.KEYFRAME then
				local km = stream:read_bytes(4)
				if km == "KFRM" then
					local kidx = stream:read_uvarint() or #kf_index
					local t_ms = stream:read_uvarint() or duration_ms
					local frame = stream:read_uvarint() or total_frames
					kf_index[#kf_index + 1] = {
						kf_index = kidx,
						t_ms = t_ms,
						frame = frame,
						file_offset = rec_off,
					}
					if t_ms > duration_ms then duration_ms = t_ms end
				end
			elseif rtype == REC.PLAYER_META then
				local _gid = stream:read_uvarint()
				local slot_index = stream:read_u8()
				local pflags = stream:read_u8()
				local xp = stream:read_u32le()
				local owner_peer = stream:read_str_id(dict)
				local name = stream:read_str_id(dict)
				local platform = stream:read_str_id(dict)
				if slot_index then
					roster_by_slot[slot_index] = {
						slot_index = slot_index,
						player_flags = pflags or 0,
						using_random_loadout = ((pflags or 0) % 2) >= 1,
						owned = (floor((pflags or 0) / 2) % 2) >= 1,
						xp = xp or 0,
						peer_id = owner_peer or "",
						owner_peer = owner_peer or "",
						name = name or "",
						platform = platform or "",
					}
				end
			end
			stream:seek(payload_end)
			last_valid_end = payload_end
		end

		local roster = {}
		for slot = 1, 8 do
			if roster_by_slot[slot] then
				roster[#roster + 1] = roster_by_slot[slot]
			end
		end
		return dict, kf_index, roster, duration_ms, total_frames, last_valid_end
	end

	local function open_nrec_stream(stream, path_label)
		local hdr, body_start_or_err = parse_header(stream)
		if not hdr then
			stream:close()
			return nil, body_start_or_err
		end
		local body_start = body_start_or_err

		local has_footer = false
		local footer = nil
		local dict = {}
		local kf_index = {}
		local roster = {}
		local duration_ms = 0
		local total_frames = 0
		local body_end = stream.size

		if stream.size >= body_start + 16 then
			stream:seek(stream.size - 16)
			local foff = stream:read_u64le()
			local tver = stream:read_u16le()
			local _tres = stream:read_u16le()
			local tmagic = stream:read_bytes(4)
			if tmagic == "NEND" and tver == CFG.FORMAT_VERSION and foff and foff >= body_start and foff < stream.size - 16 then
				local ft, ferr = parse_footer_at(stream, foff)
				if ft then
					has_footer = true
					footer = ft
					dict = ft.dict
					kf_index = ft.kf_index
					roster = ft.roster
					duration_ms = ft.duration_ms
					total_frames = ft.total_frames
					body_end = foff
				end
			end
		end

		if not has_footer then
			dict, kf_index, roster, duration_ms, total_frames, body_end =
				scan_truncated_body(stream, body_start, hdr.initial_players)
		end

		if #roster == 0 and hdr.initial_players then
			for i = 1, #hdr.initial_players do
				roster[i] = hdr.initial_players[i]
			end
		end

		-- 确保 kf_index 按 t_ms 升序
		if #kf_index > 1 then
			tsort(kf_index, function(a, b)
				if a.t_ms ~= b.t_ms then return a.t_ms < b.t_ms end
				return a.file_offset < b.file_offset
			end)
		end

		stream:seek(body_start)
		return setmetatable({
			path = path_label or "",
			stream = stream,
			header = hdr,
			footer = footer,
			has_footer = has_footer,
			dict = dict,
			kf_index = kf_index,
			roster = roster,
			duration_ms = duration_ms,
			total_frames = total_frames,
			body_start = body_start,
			body_end = body_end,
		}, NrecFile)
	end

	function NrecFile.open(path)
		local stream, err = NrecStream.from_file(path)
		if not stream then
			return nil, err
		end
		return open_nrec_stream(stream, path)
	end

	function NrecFile.from_string(data, label)
		local stream = NrecStream.from_string(data)
		return open_nrec_stream(stream, label or "<memory>")
	end

	function NrecFile:close()
		if self.stream then
			self.stream:close()
			self.stream = nil
		end
	end

	function NrecFile:seek_to_body_start()
		return self.stream:seek(self.body_start)
	end

	function NrecFile:tell()
		return self.stream:tell()
	end

	function NrecFile:decode_keyframe_payload(payload_end)
		local s = self.stream
		local dict = self.dict
		local km = s:read_bytes(4)
		if km ~= "KFRM" then
			return nil, "关键帧魔数错误: " .. tostring(km)
		end
		local kf_index = s:read_uvarint()
		local t_ms = s:read_uvarint()
		local frame = s:read_uvarint()

		-- 部分一：存活对象全量快照
		local obj_count = s:read_uvarint() or 0
		local objects = {}
		for _ = 1, obj_count do
			local go_id = s:read_uvarint()
			local kind = s:read_u8()
			local go_type = s:read_str_id(dict)
			local owner_peer = s:read_str_id(dict)
			local fcnt = s:read_uvarint() or 0
			local fields = {}
			for _f = 1, fcnt do
				local fname = s:read_str_id(dict)
				local fval, ferr = s:read_value(dict)
				if ferr then return nil, ferr end
				fields[fname] = fval
			end
			objects[go_id] = {
				go_id = go_id,
				kind = kind,
				go_type = go_type,
				owner_peer = owner_peer,
				fields = fields,
			}
		end

		-- 部分二：中途加入补发状态
		local s2 = {
			destroyed_levels = {},
			found_hidden = {},
			stratagem_infos = {},
			grenade_infos = {},
			mission_states = {},
			anim_states = {},
			extract_countdowns = {},
			fortify_states = {},
			patrol_hud = {},
			pg_time = nil,
			respawn_pos = nil,
			camera_pos = nil,
		}

		local dl_cnt = s:read_uvarint() or 0
		for i = 1, dl_cnt do
			s2.destroyed_levels[i] = s:read_uvarint()
		end

		local fh_cnt = s:read_uvarint() or 0
		for i = 1, fh_cnt do
			s2.found_hidden[i] = s:read_uvarint()
		end

		local si_cnt = s:read_uvarint() or 0
		for i = 1, si_cnt do
			local gid = s:read_uvarint()
			local slot_i = s:read_u8()
			local sid = s:read_uvarint()
			local upg = s:read_u8()
			local cd = s:read_f32le()
			s2.stratagem_infos[i] = {
				go_id = gid, slot_index = slot_i, stratagem_id = sid,
				upgrade_value = upg, cooldown_timer = cd,
			}
		end

		local gi_cnt = s:read_uvarint() or 0
		for i = 1, gi_cnt do
			local gid = s:read_uvarint()
			local gpath = s:read_str_id(dict)
			s2.grenade_infos[i] = { go_id = gid, grenade_path = gpath }
		end

		local ms_cnt = s:read_uvarint() or 0
		for i = 1, ms_cnt do
			local gid = s:read_uvarint()
			local mstate = s:read_u8()
			s2.mission_states[i] = { go_id = gid, mission_state = mstate }
		end

		local as_cnt = s:read_uvarint() or 0
		for i = 1, as_cnt do
			local gid = s:read_uvarint()
			local astate, aerr = s:read_value(dict)
			if aerr then return nil, aerr end
			s2.anim_states[i] = { go_id = gid, anim_state = astate }
		end

		local ec_cnt = s:read_uvarint() or 0
		for i = 1, ec_cnt do
			local gid = s:read_uvarint()
			local timer = s:read_f32le()
			local total_time = s:read_f32le()
			s2.extract_countdowns[i] = { go_id = gid, timer = timer, total_time = total_time }
		end

		local fs_cnt = s:read_uvarint() or 0
		for i = 1, fs_cnt do
			local gid = s:read_uvarint()
			local wave = s:read_uvarint()
			local cap_ms = s:read_uvarint()
			local all_waves = s:read_u8()
			local autodrop = s:read_f32le()
			s2.fortify_states[i] = {
				go_id = gid,
				current_wave = wave,
				capture_time_left_ms = cap_ms,
				all_waves_spawned = (all_waves == 1),
				autodrop_time_left = autodrop,
			}
		end

		local ph_cnt = s:read_uvarint() or 0
		for i = 1, ph_cnt do
			local x = s:read_f32le()
			local y = s:read_f32le()
			local amt = s:read_uvarint()
			s2.patrol_hud[i] = { x = x, y = y, amount = amt }
		end

		local eflags = s:read_u8() or 0
		if (eflags % 2) >= 1 then
			s2.pg_time = s:read_f32le()
		end
		if (floor(eflags / 2) % 2) >= 1 then
			local rx = s:read_f32le()
			local ry = s:read_f32le()
			local rz = s:read_f32le()
			s2.respawn_pos = { _nt = "v3", x = rx, y = ry, z = rz }
		end
		if (floor(eflags / 4) % 2) >= 1 then
			local cx = s:read_f32le()
			local cy = s:read_f32le()
			local cz = s:read_f32le()
			s2.camera_pos = { _nt = "v3", x = cx, y = cy, z = cz }
		end

		s:seek(payload_end)
		return {
			kf_index = kf_index,
			t_ms = t_ms,
			frame = frame,
			objects = objects,
			s2 = s2,
			next_offset = payload_end,
		}
	end

	function NrecFile:read_keyframe_at(file_offset)
		local s = self.stream
		local ok, err = s:seek(file_offset)
		if not ok then return nil, err end
		local rtype = s:read_u8()
		if rtype ~= REC.KEYFRAME then
			return nil, "偏移处非关键帧记录: " .. tostring(rtype)
		end
		local plen = s:read_uvarint()
		if not plen then
			return nil, "关键帧长度截断"
		end
		local payload_end = s:tell() + plen
		return self:decode_keyframe_payload(payload_end)
	end

	-- 读取下一条正文记录；skip_kf 为 true 时直接跳过 KEYFRAME/PLAYER_META 负载
	function NrecFile:read_next_record(skip_kf)
		local s = self.stream
		local rec_off = s:tell()
		if rec_off >= self.body_end then
			return nil, nil
		end
		local rtype = s:read_u8()
		if not rtype or rtype == REC.FOOTER then
			return nil, nil
		end
		local plen = s:read_uvarint()
		if not plen then
			return nil, "记录长度截断"
		end
		local payload_start = s:tell()
		local payload_end = payload_start + plen
		if payload_end > self.body_end then
			return nil, nil
		end
		local dict = self.dict

		if rtype == REC.DICT_ADD then
			local sid = s:read_uvarint()
			local txt = s:read_raw_str()
			if sid and txt then
				dict[sid] = txt
			end
			s:seek(payload_end)
			return rtype, { str_id = sid, text = txt }, rec_off, payload_end
		elseif rtype == REC.FRAME then
			local t_ms = s:read_uvarint() or 0
			local frame = s:read_uvarint() or 0
			local dt_ms = s:read_uvarint() or 0
			s:seek(payload_end)
			return rtype, { t_ms = t_ms, frame = frame, dt_ms = dt_ms }, rec_off, payload_end
		elseif rtype == REC.GO_CREATE then
			local go_id = s:read_uvarint()
			local kind = s:read_u8()
			local go_type = s:read_str_id(dict)
			local owner_peer = s:read_str_id(dict)
			local fcnt = s:read_uvarint() or 0
			local fields = {}
			for _ = 1, fcnt do
				local fname = s:read_str_id(dict)
				local fval, ferr = s:read_value(dict)
				if ferr then return nil, ferr end
				fields[fname] = fval
			end
			s:seek(payload_end)
			return rtype, {
				go_id = go_id, kind = kind, go_type = go_type,
				owner_peer = owner_peer, fields = fields,
			}, rec_off, payload_end
		elseif rtype == REC.GO_UPDATE then
			local go_id = s:read_uvarint()
			local source = s:read_u8()
			local fcnt = s:read_uvarint() or 0
			local updates = {}
			for i = 1, fcnt do
				local fname = s:read_str_id(dict)
				local fval, ferr = s:read_value(dict)
				if ferr then return nil, ferr end
				updates[i] = { fname, fval }
			end
			s:seek(payload_end)
			return rtype, { go_id = go_id, source = source, updates = updates }, rec_off, payload_end
		elseif rtype == REC.GO_DESTROY then
			local go_id = s:read_uvarint()
			local destroyer_peer = s:read_str_id(dict)
			s:seek(payload_end)
			return rtype, { go_id = go_id, destroyer_peer = destroyer_peer }, rec_off, payload_end
		elseif rtype == REC.GO_MIGRATE then
			local go_id = s:read_uvarint()
			local new_owner = s:read_str_id(dict)
			local old_owner = s:read_str_id(dict)
			s:seek(payload_end)
			return rtype, { go_id = go_id, new_owner_peer = new_owner, old_owner_peer = old_owner }, rec_off, payload_end
		elseif rtype == REC.RPC then
			local direction = s:read_u8()
			local target_mode = s:read_u8()
			local sender_peer = s:read_str_id(dict)
			local rpc_name = s:read_str_id(dict)
			local tp_cnt = s:read_uvarint() or 0
			local target_peers = {}
			for i = 1, tp_cnt do
				target_peers[i] = s:read_str_id(dict)
			end
			local arg_cnt = s:read_uvarint() or 0
			local args = {}
			for i = 1, arg_cnt do
				local av, aerr = s:read_value(dict)
				if aerr then return nil, aerr end
				args[i] = av
			end
			s:seek(payload_end)
			return rtype, {
				direction = direction,
				target_mode = target_mode,
				sender_peer = sender_peer,
				rpc_name = rpc_name,
				target_peers = target_peers,
				arg_count = arg_cnt,
				args = args,
			}, rec_off, payload_end
		elseif rtype == REC.KEYFRAME then
			if skip_kf then
				s:seek(payload_end)
				return rtype, nil, rec_off, payload_end
			end
			local kf, kerr = self:decode_keyframe_payload(payload_end)
			if kerr then return nil, kerr end
			return rtype, kf, rec_off, payload_end
		else
			-- PLAYER_META 或未知扩展记录：安全跳过
			s:seek(payload_end)
			return rtype, nil, rec_off, payload_end
		end
	end

	-- -------------------------------------------------------------------------
	-- 纯 Lua VirtualGameSession（完整实现全部 GameSession 接口，owned 恒为 false）
	-- -------------------------------------------------------------------------
	local VirtualGameSession = {}
	VirtualGameSession.__index = VirtualGameSession

	local function default_materialize(v)
		if raw_type(v) ~= "table" then
			return v
		end
		return clone_shadow(v)
	end

	function VirtualGameSession.new(opts)
		opts = opts or {}
		return setmetatable({
			_is_virtual_session = true,
			objects = {},
			host_peer = opts.host_peer or "__replay_host__",
			my_peer = opts.my_peer or "__local_spectator__",
			peer_list = opts.peer_list or { opts.host_peer or "__replay_host__" },
			in_session_flag = true,
			fields_arrays = opts.fields_arrays or {}, -- [go_type] = { [bidx] = fname }
			field_types = opts.field_types or {}, -- [go_type] = { [fname] = ftype }
			materialize = opts.materialize or default_materialize,
			default_for_type = opts.default_for_type,
			batch_scratch = {},
		}, VirtualGameSession)
	end

	-- 内部接口：供回放引擎写入
	function VirtualGameSession:replay_create(go_id, kind, go_type, owner_peer, fields)
		self.objects[go_id] = {
			go_id = go_id,
			kind = kind,
			go_type = go_type,
			owner_peer = owner_peer,
			fields = fields or {},
			dirty = true,
		}
	end

	function VirtualGameSession:replay_update(go_id, updates)
		local obj = self.objects[go_id]
		if not obj then return false end
		local f = obj.fields
		for i = 1, #updates do
			local pair = updates[i]
			f[pair[1]] = pair[2]
		end
		obj.dirty = true
		return true
	end

	function VirtualGameSession:replay_migrate(go_id, new_owner_peer)
		local obj = self.objects[go_id]
		if not obj then return false end
		obj.owner_peer = new_owner_peer
		return true
	end

	function VirtualGameSession:replay_destroy(go_id)
		self.objects[go_id] = nil
	end

	function VirtualGameSession:replay_replace_all(new_objects)
		self.objects = {}
		for gid, obj in pairs(new_objects) do
			self.objects[gid] = {
				go_id = obj.go_id,
				kind = obj.kind,
				go_type = obj.go_type,
				owner_peer = obj.owner_peer,
				fields = clone_fields(obj.fields),
				dirty = true,
			}
		end
	end

	function VirtualGameSession:mark_all_dirty()
		for _, obj in pairs(self.objects) do
			obj.dirty = true
		end
	end

	-- 对外 GameSession 兼容方法（冒号与点号调用均支持）
	function VirtualGameSession:in_session(peer_id)
		if not self.in_session_flag then
			return false
		end
		if peer_id == nil then
			return true
		end
		if peer_id == self.my_peer then
			return true
		end
		for i = 1, #self.peer_list do
			if self.peer_list[i] == peer_id then
				return true
			end
		end
		return false
	end

	function VirtualGameSession:game_session_host()
		return self.host_peer
	end

	function VirtualGameSession:other_peers()
		local out = {}
		for i = 1, #self.peer_list do
			local p = self.peer_list[i]
			if p ~= self.my_peer then
				out[#out + 1] = p
			end
		end
		return out
	end

	function VirtualGameSession:synchronized_peers()
		return self:other_peers()
	end

	function VirtualGameSession:peers()
		local out = self:other_peers()
		out[#out + 1] = self.my_peer
		return out
	end

	function VirtualGameSession:host_error()
		return false
	end

	function VirtualGameSession:broken_connection()
		return nil
	end

	function VirtualGameSession:wants_to_leave()
		return nil
	end

	function VirtualGameSession:leave()
		self.in_session_flag = false
	end

	function VirtualGameSession:shutdown_game_session_host()
		self.in_session_flag = false
	end

	function VirtualGameSession:make_game_session_host()
		return
	end

	function VirtualGameSession:game_object_exists(go_id)
		return go_id ~= nil and self.objects[go_id] ~= nil
	end

	function VirtualGameSession:game_object_type(go_id)
		local obj = go_id and self.objects[go_id]
		return obj and obj.go_type or nil
	end

	function VirtualGameSession:game_object_is_type(go_id, expected_type)
		local obj = go_id and self.objects[go_id]
		return obj ~= nil and obj.go_type == expected_type
	end

	-- 硬规矩：回放端所有对象恒为非本地拥有
	function VirtualGameSession:game_object_owned(_go_id)
		return false
	end

	function VirtualGameSession:game_object_owner(go_id)
		local obj = go_id and self.objects[go_id]
		return obj and obj.owner_peer or self.host_peer
	end

	function VirtualGameSession:objects_owned_by(peer_id)
		local out = {}
		for gid, obj in pairs(self.objects) do
			if obj.owner_peer == peer_id then
				out[#out + 1] = gid
			end
		end
		return out
	end

	function VirtualGameSession:game_object_field(go_id, field_name)
		local obj = go_id and self.objects[go_id]
		if not obj then
			return nil
		end
		local v = obj.fields[field_name]
		if v == nil and self.default_for_type then
			local ft_map = self.field_types[obj.go_type]
			local ftype = ft_map and ft_map[field_name]
			if ftype then
				return self.default_for_type(ftype)
			end
			return nil
		end
		return self.materialize(v)
	end

	function VirtualGameSession:game_object_field_batched(go_id, only_update_when_changed)
		local obj = go_id and self.objects[go_id]
		if not obj then
			return nil
		end
		if only_update_when_changed and not obj.dirty then
			return nil
		end
		local farr = self.fields_arrays[obj.go_type]
		if not farr then
			return nil
		end
		local out = self.batch_scratch
		local f = obj.fields
		local mat = self.materialize
		local ft_map = self.field_types[obj.go_type]
		local def_fn = self.default_for_type
		local n = #farr
		for i = 1, n do
			local fname = farr[i]
			if fname then
				local v = f[fname]
				if v == nil and def_fn and ft_map then
					local ftype = ft_map[fname]
					out[i] = ftype and def_fn(ftype) or nil
				else
					out[i] = mat(v)
				end
			else
				out[i] = nil
			end
		end
		for i = n + 1, #out do
			out[i] = nil
		end
		if only_update_when_changed then
			obj.dirty = false
		end
		return out
	end

	-- 回放端外部组件尝试回写/创删对象时全部静默拦截
	function VirtualGameSession:set_game_object_field(_go_id, _field_name, _val)
		return
	end

	function VirtualGameSession:create_game_object(_go_type, _init_data)
		return CFG.INVALID_GO_ID
	end

	function VirtualGameSession:destroy_game_object(_go_id)
		return
	end

	function VirtualGameSession:migrate_game_object(_go_id, _new_owner)
		return
	end

	-- -------------------------------------------------------------------------
	-- 时间轴播放器与 Seek 引擎（ReplayPlayer）
	-- -------------------------------------------------------------------------
	local ReplayPlayer = {}
	ReplayPlayer.__index = ReplayPlayer

	local function build_peer_mapper(nrec, real_my_peer)
		local raw_host = nrec.header.host_peer_id or ""
		local function map_peer(raw_p)
			if not raw_p or raw_p == "" then
				return "__replay_host__"
			end
			if real_my_peer and real_my_peer ~= "" and raw_p == real_my_peer then
				return "__replay_self__"
			end
			return raw_p
		end
		local vhost = map_peer(raw_host)
		local peer_set = {}
		local peer_list = {}
		local function add_peer(p)
			local mp = map_peer(p)
			if not peer_set[mp] then
				peer_set[mp] = true
				peer_list[#peer_list + 1] = mp
			end
		end
		add_peer(raw_host)
		for i = 1, #nrec.roster do
			add_peer(nrec.roster[i].peer_id or nrec.roster[i].owner_peer)
		end
		return map_peer, vhost, peer_list
	end

	function ReplayPlayer.new(nrec, opts)
		opts = opts or {}
		local real_my_peer = opts.real_my_peer or "__local_spectator__"
		local map_peer, vhost, peer_list = build_peer_mapper(nrec, real_my_peer)
		local vsession = VirtualGameSession.new({
			host_peer = vhost,
			my_peer = real_my_peer,
			peer_list = peer_list,
			fields_arrays = opts.fields_arrays,
			field_types = opts.field_types,
			materialize = opts.materialize,
			default_for_type = opts.default_for_type,
		})
		nrec:seek_to_body_start()
		return setmetatable({
			nrec = nrec,
			vsession = vsession,
			adapter = opts.adapter or {},
			map_peer = map_peer,
			virtual_host_peer = vhost,
			peer_list = peer_list,
			time_ms = 0,
			duration_ms = nrec.duration_ms or 0,
			stream_t_ms = 0,
			stream_frame = 0,
			pending_frame = nil,
			paused = false,
			speed_idx = CFG.SPEED_DEFAULT_IDX,
			speed = CFG.SPEED_STEPS[CFG.SPEED_DEFAULT_IDX],
			ended = false,
			is_seeking = false,
			mission_outcome = nil, -- nil / "COMPLETED" / "FAILED"
			last_camera_pos = nil,
			live_destroyed_levels = {}, -- [level_id] = true
			stats = {
				records_consumed = 0,
				go_created = 0,
				go_updated = 0,
				go_destroyed = 0,
				go_migrated = 0,
				rpc_dispatched = 0,
				rpc_blocked = 0,
				seeks = 0,
			},
		}, ReplayPlayer)
	end

	function ReplayPlayer:close()
		if self.nrec then
			self.nrec:close()
			self.nrec = nil
		end
	end

	function ReplayPlayer:set_speed(new_speed)
		if raw_type(new_speed) ~= "number" or new_speed ~= new_speed then
			return
		end
		if new_speed < CFG.SPEED_MIN then new_speed = CFG.SPEED_MIN end
		if new_speed > CFG.SPEED_MAX then new_speed = CFG.SPEED_MAX end
		self.speed = new_speed
	end

	function ReplayPlayer:step_speed(delta)
		local idx = self.speed_idx + delta
		if idx < 1 then idx = 1 end
		if idx > #CFG.SPEED_STEPS then idx = #CFG.SPEED_STEPS end
		self.speed_idx = idx
		self.speed = CFG.SPEED_STEPS[idx]
		return self.speed
	end

	-- 辅助：二分查找 <= target_ms 的最后一个关键帧
	function ReplayPlayer:find_keyframe_index(target_ms)
		local kfs = self.nrec.kf_index
		local n = #kfs
		if n == 0 or target_ms < kfs[1].t_ms then
			return nil
		end
		local lo, hi = 1, n
		local best = 1
		while lo <= hi do
			local mid = floor((lo + hi) / 2)
			if kfs[mid].t_ms <= target_ms then
				best = mid
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
		return best, kfs[best]
	end

	-- 正常播放单条记录分发
	function ReplayPlayer:apply_record_live(rtype, rec)
		local vs = self.vsession
		local ad = self.adapter
		local st = self.stats
		st.records_consumed = st.records_consumed + 1

		if rtype == REC.GO_CREATE then
			local owner = self.map_peer(rec.owner_peer)
			vs:replay_create(rec.go_id, rec.kind, rec.go_type, owner, rec.fields)
			st.go_created = st.go_created + 1
			if ad.on_go_created then
				ad.on_go_created(rec.go_id, owner, rec.kind, rec.go_type)
			end
		elseif rtype == REC.GO_UPDATE then
			vs:replay_update(rec.go_id, rec.updates)
			st.go_updated = st.go_updated + 1
			if ad.on_go_updated then
				ad.on_go_updated(rec.go_id, rec.updates)
			end
		elseif rtype == REC.GO_MIGRATE then
			local new_owner = self.map_peer(rec.new_owner_peer)
			vs:replay_migrate(rec.go_id, new_owner)
			st.go_migrated = st.go_migrated + 1
		elseif rtype == REC.GO_DESTROY then
			local destroyer = self.map_peer(rec.destroyer_peer)
			if ad.on_go_destroyed then
				ad.on_go_destroyed(rec.go_id, destroyer)
			end
			vs:replay_destroy(rec.go_id)
			st.go_destroyed = st.go_destroyed + 1
		elseif rtype == REC.RPC then
			local rname = rec.rpc_name
			local rcls = classify_rpc(rname)
			if rcls == "block" then
				st.rpc_blocked = st.rpc_blocked + 1
				return
			end
			local sender = self.map_peer(rec.sender_peer)
			if rcls == "mission_done" then
				local completed = rec.args[1] and true or false
				self.mission_outcome = completed and "COMPLETED" or "FAILED"
				if ad.on_mission_done then
					ad.on_mission_done(completed, sender)
				end
				st.rpc_dispatched = st.rpc_dispatched + 1
				return
			end
			if rname == "rpc_sync_deleted_level_entity" then
				local lid = rec.args[1]
				if raw_type(lid) == "number" then
					self.live_destroyed_levels[lid] = true
				end
			end
			st.rpc_dispatched = st.rpc_dispatched + 1
			if ad.on_rpc then
				ad.on_rpc(rname, sender, rec.args, rec.arg_count)
			end
		end
	end

	-- 推进时钟并消费直到 replay.time_ms 的全部记录
	function ReplayPlayer:step(dt_sec)
		if self.paused or self.ended or not self.nrec then
			return 0
		end
		local d = raw_type(dt_sec) == "number" and dt_sec or 0
		if d < 0 then d = 0 end
		if d > CFG.MAX_FRAME_DT then d = CFG.MAX_FRAME_DT end

		self.time_ms = self.time_ms + d * 1000 * self.speed
		return self:pump_until(self.time_ms)
	end

	function ReplayPlayer:pump_until(limit_ms)
		local nrec = self.nrec
		if not nrec then return 0 end
		local consumed = 0

		-- 先处理上次停在未来的帧锚点
		if self.pending_frame then
			if self.pending_frame.t_ms > limit_ms then
				return 0
			end
			self.stream_t_ms = self.pending_frame.t_ms
			self.stream_frame = self.pending_frame.frame
			self.pending_frame = nil
		end

		while consumed < CFG.MAX_RECORDS_PER_FRAME do
			local rtype, rec, _off, _next = nrec:read_next_record(true)
			if not rtype then
				if rec then
					error("读取 .nrec 记录失败: " .. tostring(rec))
				end
				-- 到达录像末尾，自动暂停在最后一刻供用户回拖
				if self.duration_ms > 0 and self.time_ms < self.duration_ms then
					self.time_ms = self.duration_ms
				end
				self.ended = true
				self.paused = true
				break
			end
			if rtype == REC.FRAME then
				if rec.t_ms > limit_ms then
					self.pending_frame = rec
					break
				end
				self.stream_t_ms = rec.t_ms
				self.stream_frame = rec.frame
			elseif rtype == REC.DICT_ADD or rtype == REC.KEYFRAME or rtype == REC.PLAYER_META then
				-- DICT_ADD 已在 read_next_record 内更新，KEYFRAME/PLAYER_META 顺序播放跳过
			else
				self:apply_record_live(rtype, rec)
			end
			consumed = consumed + 1
		end
		return consumed
	end

	-- 辅助：判断影值中目标角色/实体是否存活（health 组件 hitpoints > constitution）
	local function is_target_alive_in_shadow(obj)
		local f = obj and obj.fields
		if not f then return true end
		local hp = f.hitpoints
		if raw_type(hp) ~= "number" then
			return true
		end
		local con = raw_type(f.constitution) == "number" and f.constitution or 0
		return hp > con
	end

	-- 统一前/后 Seek：二分关键帧 → 纯内存快进到 target_ms → 一次性 3D 差量同步 → 补发 Section 2 + 状态 RPC
	function ReplayPlayer:seek(target_ms)
		if not self.nrec then return false end
		if target_ms < 0 then target_ms = 0 end
		if self.duration_ms > 0 and target_ms > self.duration_ms then
			target_ms = self.duration_ms
		end
		target_ms = floor(target_ms + 0.5)

		self.is_seeking = true
		self.stats.seeks = self.stats.seeks + 1

		-- 1) 二分查找 <= target_ms 的最近关键帧
		local _kf_idx, kf_entry = self:find_keyframe_index(target_ms)
		local target_objs = {}
		local s2 = {
			destroyed_levels = {},
			found_hidden = {},
			stratagem_infos = {},
			grenade_infos = {},
			mission_states = {},
			anim_states = {},
			extract_countdowns = {},
			fortify_states = {},
			patrol_hud = {},
			pg_time = nil,
			respawn_pos = nil,
			camera_pos = nil,
		}
		local cur_t_ms = 0
		local cur_frame = 0

		if kf_entry then
			local kf, kerr = self.nrec:read_keyframe_at(kf_entry.file_offset)
			if not kf then
				self.is_seeking = false
				error("Seek 解码关键帧失败: " .. tostring(kerr))
			end
			for gid, obj in pairs(kf.objects) do
				target_objs[gid] = {
					go_id = obj.go_id,
					kind = obj.kind,
					go_type = obj.go_type,
					owner_peer = self.map_peer(obj.owner_peer),
					fields = obj.fields,
				}
			end
			s2 = kf.s2
			cur_t_ms = kf.t_ms
			cur_frame = kf.frame
		else
			self.nrec:seek_to_body_start()
		end

		-- 将 s2 转成方便快进增量覆写的索引结构
		local dl_set = {}
		for i = 1, #s2.destroyed_levels do
			dl_set[s2.destroyed_levels[i]] = true
		end
		local found_hidden = s2.found_hidden
		local strat_map = {} -- [gid][slot_i] = entry
		for i = 1, #s2.stratagem_infos do
			local e = s2.stratagem_infos[i]
			strat_map[e.go_id] = strat_map[e.go_id] or {}
			strat_map[e.go_id][e.slot_index] = e
		end
		local gren_map = {} -- [gid] = path
		for i = 1, #s2.grenade_infos do
			local e = s2.grenade_infos[i]
			gren_map[e.go_id] = e.grenade_path
		end
		local mstate_map = {} -- [gid] = mission_state_int
		for i = 1, #s2.mission_states do
			local e = s2.mission_states[i]
			mstate_map[e.go_id] = e.mission_state
		end
		local anim_map = {} -- [gid] = anim_state_array
		for i = 1, #s2.anim_states do
			local e = s2.anim_states[i]
			anim_map[e.go_id] = e.anim_state
		end
		local extract_map = {} -- [gid] = { timer, total_time }
		for i = 1, #s2.extract_countdowns do
			local e = s2.extract_countdowns[i]
			extract_map[e.go_id] = { timer = e.timer, total_time = e.total_time }
		end
		local fortify_map = {} -- [gid] = { wave, cap_ms, all_waves, autodrop }
		for i = 1, #s2.fortify_states do
			local e = s2.fortify_states[i]
			fortify_map[e.go_id] = e
		end
		local patrol_hud = s2.patrol_hud
		local pg_time = s2.pg_time
		local respawn_pos = s2.respawn_pos
		local camera_pos = s2.camera_pos

		-- 快进区间内其它 A 类状态 RPC 追踪表
		local ff_seats = {} -- [passenger_gid] = { sender, vehicle_gid, passenger_gid, seat_idx }
		local ff_seat_locks = {} -- [vehicle_gid .. ":" .. seat_idx] = { sender, args, n }
		local ff_unit_latest = {} -- [rpc_name .. ":" .. gid] = { rname, sender, gid, args, n }
		local ff_shield_walls = {} -- [gid] = { sender, args, n }
		local ff_reset_beacons = {} -- [gid] = sender
		local ff_boss_activated = nil
		local ff_mission_outcome = nil
		local ff_patrol_rpc = nil -- 若快进区间出现 rpc_patrol_positions，优先用原包

		-- 2) 纯 Lua 内存快进 kf -> target_ms（零 3D 实体折腾）
		local pending_frame = nil
		local hit_eof = false
		while true do
			local rtype, rec = self.nrec:read_next_record(true)
			if not rtype then
				if rec then
					self.is_seeking = false
					error("Seek 快进读取失败: " .. tostring(rec))
				end
				hit_eof = true
				break
			end
			if rtype == REC.FRAME then
				if rec.t_ms > target_ms then
					pending_frame = rec
					break
				end
				cur_t_ms = rec.t_ms
				cur_frame = rec.frame
			elseif rtype == REC.GO_CREATE then
				target_objs[rec.go_id] = {
					go_id = rec.go_id,
					kind = rec.kind,
					go_type = rec.go_type,
					owner_peer = self.map_peer(rec.owner_peer),
					fields = rec.fields,
				}
			elseif rtype == REC.GO_UPDATE then
				local obj = target_objs[rec.go_id]
				if obj then
					local f = obj.fields
					for i = 1, #rec.updates do
						local pair = rec.updates[i]
						f[pair[1]] = pair[2]
					end
				end
			elseif rtype == REC.GO_MIGRATE then
				local obj = target_objs[rec.go_id]
				if obj then
					obj.owner_peer = self.map_peer(rec.new_owner_peer)
				end
			elseif rtype == REC.GO_DESTROY then
				local gid = rec.go_id
				target_objs[gid] = nil
				strat_map[gid] = nil
				gren_map[gid] = nil
				mstate_map[gid] = nil
				anim_map[gid] = nil
				extract_map[gid] = nil
				fortify_map[gid] = nil
				ff_seats[gid] = nil
				ff_shield_walls[gid] = nil
			elseif rtype == REC.RPC then
				local rname = rec.rpc_name
				local rcls = classify_rpc(rname)
				local sender = self.map_peer(rec.sender_peer)
				local a = rec.args
				if rcls == "mission_done" then
					ff_mission_outcome = (a[1] and true or false) and "COMPLETED" or "FAILED"
				elseif rcls == "state" then
					if rname == "rpc_stratagem_info" and raw_type(a[1]) == "number" then
						local gid, slot_i = a[1], a[2] or 1
						strat_map[gid] = strat_map[gid] or {}
						strat_map[gid][slot_i] = {
							go_id = gid, slot_index = slot_i,
							stratagem_id = a[3] or 0, upgrade_value = a[4] or 0,
							cooldown_timer = a[5] or 0,
						}
					elseif rname == "rpc_grenade_info" and raw_type(a[1]) == "number" then
						gren_map[a[1]] = a[2] or ""
					elseif rname == "rpc_on_mission_state_changed" and raw_type(a[1]) == "number" then
						mstate_map[a[1]] = a[2] or 0
					elseif rname == "rpc_animation_state" and raw_type(a[1]) == "number" then
						anim_map[a[1]] = a[2]
					elseif rname == "rpc_extraction_countdown" and raw_type(a[1]) == "number" then
						extract_map[a[1]] = { timer = a[2] or 0, total_time = a[3] or 0 }
						ff_reset_beacons[a[1]] = nil
					elseif rname == "rpc_reset_beacon" and raw_type(a[1]) == "number" then
						extract_map[a[1]] = nil
						ff_reset_beacons[a[1]] = sender
					elseif rname == "rpc_update_objectve" and raw_type(a[1]) == "number" then
						local fe = fortify_map[a[1]] or { go_id = a[1], autodrop_time_left = 0 }
						fe.current_wave = a[2] or 0
						fe.capture_time_left_ms = a[3] or 0
						fe.all_waves_spawned = a[4] and true or false
						fortify_map[a[1]] = fe
					elseif rname == "rpc_update_autodrop_time_left" and raw_type(a[1]) == "number" then
						local fe = fortify_map[a[1]] or { go_id = a[1], current_wave = 0, capture_time_left_ms = 0, all_waves_spawned = false }
						fe.autodrop_time_left = a[2] or 0
						fortify_map[a[1]] = fe
					elseif rname == "rpc_patrol_positions" then
						ff_patrol_rpc = { sender = sender, args = a, n = rec.arg_count }
					elseif rname == "rpc_sync_deleted_level_entity" and raw_type(a[1]) == "number" then
						dl_set[a[1]] = true
					elseif rname == "rpc_sync_found_hidden_objectives" and raw_type(a[1]) == "table" then
						found_hidden = a[1]
					elseif rname == "rpc_set_time_elapsed" and raw_type(a[1]) == "number" then
						pg_time = a[1]
					elseif rname == "rpc_on_spawn_position_info" and a[1] then
						respawn_pos = a[1]
					elseif rname == "rpc_on_enter_seat" and raw_type(a[2]) == "number" then
						ff_seats[a[2]] = { sender = sender, args = a, n = rec.arg_count, vehicle_gid = a[1], passenger_gid = a[2] }
					elseif rname == "rpc_on_exit_seat" and raw_type(a[2]) == "number" then
						ff_seats[a[2]] = nil
					elseif rname == "rpc_set_seat_locked" and raw_type(a[1]) == "number" then
						ff_seat_locks[tostring(a[1]) .. ":" .. tostring(a[2])] = { sender = sender, gid = a[1], args = a, n = rec.arg_count }
					elseif rname == "rpc_shield_wall_create" and raw_type(a[1]) == "number" then
						ff_shield_walls[a[1]] = { sender = sender, args = a, n = rec.arg_count }
					elseif rname == "rpc_shield_wall_destroy" and raw_type(a[1]) == "number" then
						ff_shield_walls[a[1]] = nil
					elseif rname == "rpc_on_boss_activated" then
						ff_boss_activated = sender
					elseif raw_type(a[1]) == "number" then
						ff_unit_latest[rname .. ":" .. tostring(a[1])] = {
							rname = rname, sender = sender, gid = a[1], args = a, n = rec.arg_count,
						}
					end
				end
			end
		end

		-- 3) 一次性 3D 世界差量同步（Reconcile）
		local ad = self.adapter
		local vs = self.vsession
		if ad.on_prepare_seek then
			ad.on_prepare_seek(target_ms, cur_t_ms)
		end

		-- 3a) 先决定哪些旧对象需要销毁/重建（先销毁 parented 再销毁其他，降低父子引用警告）
		local to_destroy = {}
		local reused = {}
		for gid, old_obj in pairs(vs.objects) do
			local new_obj = target_objs[gid]
			local need_recreate = false
			if not new_obj then
				need_recreate = true
			elseif old_obj.go_type ~= new_obj.go_type or old_obj.kind ~= new_obj.kind then
				need_recreate = true
			elseif old_obj.kind == 1 or old_obj.kind == 3 then
				if old_obj.fields.unit_path ~= new_obj.fields.unit_path then
					need_recreate = true
				elseif is_target_alive_in_shadow(new_obj) and ad.is_unit_dead_for_revive and ad.is_unit_dead_for_revive(gid) then
					-- 动态实体之前死了（actor/mesh/动画已破坏），往回拖到活着时重建全新单位
					need_recreate = true
				end
			elseif old_obj.kind == 2 then
				if old_obj.fields.identifier ~= new_obj.fields.identifier then
					need_recreate = true
				elseif is_target_alive_in_shadow(new_obj) and ad.is_level_wrecked and ad.is_level_wrecked(new_obj.fields.identifier) then
					-- 关卡实体之前变残骸，往回拖到完好时销毁挂接组件并交由 5.3 克隆替身重建
					need_recreate = true
				end
			end
			if need_recreate then
				to_destroy[#to_destroy + 1] = { gid = gid, kind = old_obj.kind }
			else
				reused[gid] = true
			end
		end

		-- parented(3) 先销毁，其次 dynamic(1)，再 level(2)，最后 pre_defined(0)
		local destroy_order = { [3] = 1, [1] = 2, [2] = 3, [0] = 4 }
		tsort(to_destroy, function(a, b)
			local oa, ob = destroy_order[a.kind] or 5, destroy_order[b.kind] or 5
			if oa ~= ob then return oa < ob end
			return a.gid < b.gid
		end)
		for i = 1, #to_destroy do
			local gid = to_destroy[i].gid
			if ad.on_go_destroyed then
				ad.on_go_destroyed(gid, self.virtual_host_peer)
			end
			vs:replay_destroy(gid)
		end

		-- 3b) 同步关卡实体隐藏集合：先恢复不再处于 dl_set 的关卡实体
		if ad.on_restore_level then
			for lid in pairs(self.live_destroyed_levels) do
				if not dl_set[lid] then
					ad.on_restore_level(lid)
				end
			end
		end
		-- 对在目标时刻应完好但之前变残骸的关卡实体执行恢复
		if ad.on_recover_wrecked_level then
			for _, new_obj in pairs(target_objs) do
				if new_obj.kind == 2 and new_obj.fields.identifier and is_target_alive_in_shadow(new_obj) then
					if ad.is_level_wrecked and ad.is_level_wrecked(new_obj.fields.identifier) then
						ad.on_recover_wrecked_level(new_obj.fields.identifier)
					end
				end
			end
		end

		-- 3c) 将 VirtualGameSession 替换为目标态（全量置 dirty）
		vs:replay_replace_all(target_objs)

		-- 3d) 补建缺失实体（严格按依赖顺序：0 pre_defined → 2 level → 1 dynamic → 3 parented）
		local create_order = { [0] = 1, [2] = 2, [1] = 3, [3] = 4 }
		local to_create = {}
		for gid, obj in pairs(target_objs) do
			if not reused[gid] then
				to_create[#to_create + 1] = obj
			end
		end
		tsort(to_create, function(a, b)
			local oa, ob = create_order[a.kind] or 5, create_order[b.kind] or 5
			if oa ~= ob then return oa < ob end
			return a.go_id < b.go_id
		end)
		for i = 1, #to_create do
			local obj = to_create[i]
			-- 若该关卡实体此前被隐藏，先恢复显示再 mirror
			if obj.kind == 2 and obj.fields.identifier and ad.on_restore_level then
				ad.on_restore_level(obj.fields.identifier)
			end
			if ad.on_go_created then
				ad.on_go_created(obj.go_id, obj.owner_peer, obj.kind, obj.go_type)
			end
		end

		-- 3e) 对复用的存活实体立即对齐位姿并强制刷新字段
		if ad.on_unit_pose_snap then
			for gid in pairs(reused) do
				local obj = vs.objects[gid]
				if obj then
					ad.on_unit_pose_snap(gid, obj.fields.position, obj.fields.rotation)
				end
			end
		end

		-- 4) 应用 Section 2 补发状态与快进累积的 A 类状态 RPC
		self.live_destroyed_levels = {}
		for lid in pairs(dl_set) do
			self.live_destroyed_levels[lid] = true
			if ad.on_sync_deleted_level then
				ad.on_sync_deleted_level(lid)
			elseif ad.on_rpc then
				ad.on_rpc("rpc_sync_deleted_level_entity", self.virtual_host_peer, { lid }, 1)
			end
		end

		if ad.on_rpc then
			local vh = self.virtual_host_peer
			if found_hidden and #found_hidden > 0 then
				ad.on_rpc("rpc_sync_found_hidden_objectives", vh, { found_hidden }, 1)
			end
			if pg_time ~= nil then
				ad.on_rpc("rpc_set_time_elapsed", vh, { floor(pg_time + 0.5), 0 }, 2)
			end
			if respawn_pos then
				ad.on_rpc("rpc_on_spawn_position_info", vh, { respawn_pos }, 1)
			end
			if ff_patrol_rpc then
				ad.on_rpc("rpc_patrol_positions", ff_patrol_rpc.sender, ff_patrol_rpc.args, ff_patrol_rpc.n)
			elseif patrol_hud and #patrol_hud > 0 then
				local ppos, pamt = {}, {}
				for i = 1, #patrol_hud do
					local ph = patrol_hud[i]
					ppos[i] = { ph.x, ph.y }
					pamt[i] = ph.amount or 1
				end
				ad.on_rpc("rpc_patrol_positions", vh, { ppos, pamt }, 2)
			end
			for gid, slots in pairs(strat_map) do
				if target_objs[gid] then
					for slot_i, e in pairs(slots) do
						local cd_int = mmin(1023, mmax(0, floor((e.cooldown_timer or 0) + 0.5)))
						ad.on_rpc("rpc_stratagem_info", vh, { gid, slot_i, e.stratagem_id, e.upgrade_value, cd_int }, 5)
					end
				end
			end
			for gid, gpath in pairs(gren_map) do
				if target_objs[gid] and gpath ~= "" then
					ad.on_rpc("rpc_grenade_info", vh, { gid, gpath }, 2)
				end
			end
			for gid, ms in pairs(mstate_map) do
				if target_objs[gid] then
					ad.on_rpc("rpc_on_mission_state_changed", vh, { gid, ms }, 2)
				end
			end
			for gid, astate in pairs(anim_map) do
				if target_objs[gid] and astate then
					ad.on_rpc("rpc_animation_state", vh, { gid, astate }, 2)
				end
			end
			for gid, ec in pairs(extract_map) do
				if target_objs[gid] then
					local t_int = mmin(127, mmax(0, floor((ec.timer or 0) + 0.5)))
					local tot_int = mmin(127, mmax(0, floor((ec.total_time or 0) + 0.5)))
					ad.on_rpc("rpc_extraction_countdown", vh, { gid, t_int, tot_int }, 3)
				end
			end
			for gid, sender in pairs(ff_reset_beacons) do
				if target_objs[gid] then
					ad.on_rpc("rpc_reset_beacon", sender, { gid }, 1)
				end
			end
			for gid, fe in pairs(fortify_map) do
				if target_objs[gid] then
					ad.on_rpc("rpc_update_objectve", vh, { gid, fe.current_wave or 0, fe.capture_time_left_ms or 0, fe.all_waves_spawned and true or false }, 4)
					if fe.autodrop_time_left and fe.autodrop_time_left > 0 then
						ad.on_rpc("rpc_update_autodrop_time_left", vh, { gid, floor(fe.autodrop_time_left + 0.5) }, 2)
					end
				end
			end
			for _, seat in pairs(ff_seats) do
				if target_objs[seat.vehicle_gid] and target_objs[seat.passenger_gid] then
					ad.on_rpc("rpc_on_enter_seat", seat.sender, seat.args, seat.n)
				end
			end
			for _, sl in pairs(ff_seat_locks) do
				if target_objs[sl.gid] then
					ad.on_rpc("rpc_set_seat_locked", sl.sender, sl.args, sl.n)
				end
			end
			for gid, sw in pairs(ff_shield_walls) do
				if target_objs[gid] then
					ad.on_rpc("rpc_shield_wall_create", sw.sender, sw.args, sw.n)
				end
			end
			for _, item in pairs(ff_unit_latest) do
				if target_objs[item.gid] then
					ad.on_rpc(item.rname, item.sender, item.args, item.n)
				end
			end
			if ff_boss_activated then
				ad.on_rpc("rpc_on_boss_activated", ff_boss_activated, {}, 0)
			end
		end

		-- 5) 更新时钟与状态标志，通知镜头瞬移对齐
		self.time_ms = target_ms
		self.stream_t_ms = cur_t_ms
		self.stream_frame = cur_frame
		self.pending_frame = pending_frame
		self.ended = hit_eof and (self.duration_ms > 0 and target_ms >= self.duration_ms)
		self.mission_outcome = ff_mission_outcome
		self.last_camera_pos = camera_pos
		self.is_seeking = false

		if ad.on_finish_seek then
			ad.on_finish_seek(target_ms, camera_pos, ff_mission_outcome)
		end
		return true
	end

	-- 导出纯 Lua 核心层供离线校验脚本 tools/netplay_check.lua 直接调用
	local Core = {
		CFG = CFG,
		REC = REC,
		VTYPE = VTYPE,
		RPC_CLASS = RPC_CLASS,
		classify_rpc = classify_rpc,
		clone_shadow = clone_shadow,
		shadow_equal = shadow_equal,
		decode_f32le = decode_f32le,
		decode_f64le = decode_f64le,
		NrecStream = NrecStream,
		NrecFile = NrecFile,
		VirtualGameSession = VirtualGameSession,
		ReplayPlayer = ReplayPlayer,
	}
	rawset(_G, "HellBoxNetPlayCore", Core)

	-- 若当前在离线 LuaJIT 环境下（无 Bitsquid 引擎全局），到此结束，不安装游戏钩子
	if raw_type(rawget(_G, "WorldManager")) ~= "table" or raw_type(rawget(_G, "Boot")) ~= "table" then
		return
	end

	-- =========================================================================
	-- 第二部分：HD1 游戏运行时适配层
	-- =========================================================================
	local R = {
		active = false, -- 是否处于完整回放周期（StateMissionStart ~ StateGame）
		lobby_fake = false, -- 假大厅开关（在 StateGame.on_exit 完成后关闭）
		in_game = false, -- 是否已进入 StateGame
		exiting = false, -- 是否正在退出回放返回飞船
		player = nil, -- ReplayPlayer 实例
		nrec = nil, -- 当前打开的 NrecFile
		vsession = nil, -- 当前 VirtualGameSession
		state_game = nil, -- 当前 StateGame 实例
		router = nil, -- 当前 NetworkRouter
		spawner = nil, -- 当前 EntitySpawner
		last_trigger_poll = 0,
		last_cmd_poll = 0,
		consumed_trigger_path = nil, -- 防止退出回放回到飞船后立刻循环重播
		has_faded_in = false,
		fade_in_timer = 0,
		real_dt = 0,
		post_seek_nudge_frames = 0,
		initial_pump_done = false,
		cam_mode = 0, -- 0 = ALL，1..4 = 指定玩家槽位
		cam_label = "ALL",
		-- 关卡实体"藏不删"与残骸恢复表
		level_orig_info = {}, -- [identifier] = { unit, pos={x,y,z}, rot={x,y,z,w}, level, unit_path }
		level_unit_to_id = {}, -- [unit] = identifier（包含原单位与克隆替身）
		hidden_level_ids = {}, -- [identifier] = true
		wrecked_level_ids = {}, -- [identifier] = true
		unit_level_override = {}, -- [cloned_unit] = orig_level
		-- 按键缓存
		keys = nil,
		-- Schema 缓存
		schema_loaded = false,
		fields_arrays = {},
		field_types = {},
		-- 延迟挂钩完成标记
		hooked = {},
		-- 静音/排空用空 receiver
		dummy_receiver = setmetatable({}, {
			__index = function()
				return function() end
			end,
		}),
	}
	rawset(_G, "HellBoxNetPlayState", R)

	-- 日志助手（走 HellBox 统一日志通道）
	local function log_msg(msg, level)
		local fn = rawget(_G, "HellBoxLog")
		if raw_type(fn) == "function" then
			pcall(fn, "netplay", tostring(msg), level or "INFO")
		end
	end

	local function hellbox_dir()
		local appdata = os.getenv("APPDATA")
		if not appdata or appdata == "" then
			return nil
		end
		return sgsub(appdata, "\\", "/") .. "/Arrowhead/Helldivers/hellbox/"
	end

	local function trim_line(s)
		if not s then return "" end
		s = sgsub(s, "^%s+", "")
		s = sgsub(s, "%s+$", "")
		-- 兼容用户把路径用双引号包起来的情况
		if #s >= 2 and ssub(s, 1, 1) == '"' and ssub(s, -1) == '"' then
			s = ssub(s, 2, -2)
		end
		return s
	end

	local function read_trigger_file()
		local dir = hellbox_dir()
		if not dir then return nil end
		local f = io.open(dir .. "netplay.txt", "rb")
		if not f then return nil end
		local content = f:read("*a")
		f:close()
		if not content then return nil end
		for line in string.gmatch(content, "[^\r\n]+") do
			local cleaned = trim_line(line)
			if cleaned ~= "" and ssub(cleaned, 1, 1) ~= "#" then
				return cleaned
			end
		end
		return nil
	end

	-- 影值实例化为 Bitsquid 引擎新鲜 userdata（绝不缓存跨帧）
	local function materialize_engine_value(v)
		if raw_type(v) ~= "table" then
			return v
		end
		local nt = v._nt
		if nt == "v3" then
			return Vector3(v.x or 0, v.y or 0, v.z or 0)
		elseif nt == "q" then
			return Quaternion.from_elements(v.x or 0, v.y or 0, v.z or 0, v.w or 1)
		elseif nt == "v2" then
			return Vector2(v.x or 0, v.y or 0)
		end
		local out = {}
		for i = 1, #v do
			out[i] = materialize_engine_value(v[i])
		end
		return out
	end

	-- 缺失字段安全默认值（防止 ComponentManager / read_fields 对 nil 解包崩溃）
	local function default_engine_value_for_type(ftype)
		if ftype == "position" or ftype == "vector3" or ftype == "direction" then
			return Vector3.zero()
		elseif ftype == "rotation" then
			return Quaternion.identity()
		elseif ftype == "unit" or ftype == "game_object_id" then
			return CFG.INVALID_GO_ID
		elseif ftype == "bool" then
			return false
		elseif ftype == "string" then
			return ""
		elseif ftype == "unit_array_4" or ftype == "goid_array_4" then
			return { CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID }
		elseif ftype == "unit_array_8" or ftype == "goid_array_8" then
			return {
				CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID,
				CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID,
			}
		elseif ftype == "unit_array_healbeam" then
			return { CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID }
		elseif ftype == "color" then
			return { 255, 255, 255, 255 }
		elseif ftype == "char_array" or ftype == "extended_char_array" or ftype == "map_position" or ftype == "animation_state" then
			return {}
		end
		return 0
	end

	-- 加载游戏原生 game_object_fields_lookup 与 game_object_types
	local function ensure_schema_loaded()
		if R.schema_loaded then return end
		R.schema_loaded = true
		-- 2026-11-27 更正：这两个资源游戏里有（ComponentManager.init 自己就 require 字段表），
		-- 只是不在我们反编译的脚本里。fields_arrays 是每帧位置 / 状态更新的唯一来源，不能关。
		local ok1, lookup = pcall(require, "lua/generated/game_object_fields_lookup")
		if ok1 and raw_type(lookup) == "table" then
			for go_type, fmap in pairs(lookup) do
				if raw_type(fmap) == "table" then
					local arr = {}
					for fname, bidx in pairs(fmap) do
						if raw_type(bidx) == "number" then
							arr[bidx] = fname
						end
					end
					R.fields_arrays[go_type] = arr
				end
			end
		end
		local ok2, types_tbl = pcall(require, "lua/generated/game_object_types")
		if ok2 and raw_type(types_tbl) == "table" then
			for go_type, def in pairs(types_tbl) do
				if raw_type(def) == "table" then
					local ft = {}
					for fname, fspec in pairs(def) do
						if raw_type(fspec) == "string" then
							ft[fname] = fspec
						elseif raw_type(fspec) == "table" and raw_type(fspec.type) == "string" then
							ft[fname] = fspec.type
						end
					end
					R.field_types[go_type] = ft
				end
			end
		end
		local n1, n2 = 0, 0
		for _ in pairs(R.fields_arrays) do n1 = n1 + 1 end
		for _ in pairs(R.field_types) do n2 = n2 + 1 end
		log_msg("字段表加载: fields_lookup=" .. tostring(ok1) .. " 类型数=" .. n1 .. " | game_object_types=" .. tostring(ok2) .. " 类型数=" .. n2, (n1 > 0) and "INFO" or "ERROR")
	end

	-- -------------------------------------------------------------------------
	-- 关卡实体"藏不删"与残骸克隆恢复工具
	-- -------------------------------------------------------------------------
	local function capture_level_units(spawner)
		R.level_orig_info = {}
		R.level_unit_to_id = {}
		R.hidden_level_ids = {}
		R.wrecked_level_ids = {}
		R.unit_level_override = {}
		if not spawner or raw_type(spawner.level_id_to_unit) ~= "table" then
			return
		end
		local cnt = 0
		for lid, unit in pairs(spawner.level_id_to_unit) do
			if unit and Unit.alive(unit) then
				local ok_p, px, py, pz = pcall(function()
					return Vector3.to_elements(Unit.world_position(unit, 0))
				end)
				local ok_r, rx, ry, rz, rw = pcall(function()
					return Quaternion.to_elements(Unit.world_rotation(unit, 0))
				end)
				local ok_l, lvl = pcall(Unit.level, unit)
				local ok_u, upath = pcall(function()
					if Unit.has_data(unit, "unit_path") then
						return Unit.get_data(unit, "unit_path")
					end
					return nil
				end)
				R.level_orig_info[lid] = {
					unit = unit,
					pos = ok_p and { px, py, pz } or nil,
					rot = ok_r and { rx, ry, rz, rw } or nil,
					level = ok_l and lvl or nil,
					unit_path = ok_u and upath or nil,
				}
				R.level_unit_to_id[unit] = lid
				cnt = cnt + 1
			end
		end
		log_msg("已登记关卡实体用于藏不删保护: " .. tostring(cnt), "INFO")
	end

	local function hide_level_unit_by_id(lid)
		local info = R.level_orig_info[lid]
		local unit = (R.spawner and R.spawner.level_id_to_unit and R.spawner.level_id_to_unit[lid]) or (info and info.unit)
		if not unit or not Unit.alive(unit) then
			return
		end
		R.hidden_level_ids[lid] = true
		pcall(Unit.set_unit_visibility, unit, false)
		if Unit.disable_physics then
			pcall(Unit.disable_physics, unit)
		end
		if info and info.pos then
			pcall(Unit.set_local_position, unit, 0, Vector3(info.pos[1], info.pos[2], CFG.HIDE_Z))
		end
	end

	local function restore_level_unit_by_id(lid)
		if not R.hidden_level_ids[lid] then
			return
		end
		R.hidden_level_ids[lid] = nil
		local info = R.level_orig_info[lid]
		local unit = (R.spawner and R.spawner.level_id_to_unit and R.spawner.level_id_to_unit[lid]) or (info and info.unit)
		if not unit or not Unit.alive(unit) then
			return
		end
		if info and info.pos then
			pcall(Unit.set_local_position, unit, 0, Vector3(info.pos[1], info.pos[2], info.pos[3]))
		end
		if info and info.rot then
			pcall(Unit.set_local_rotation, unit, 0, Quaternion.from_elements(info.rot[1], info.rot[2], info.rot[3], info.rot[4]))
		end
		if Unit.enable_physics then
			pcall(Unit.enable_physics, unit)
		end
		pcall(Unit.set_unit_visibility, unit, true)
	end

	-- 尝试克隆恢复已变残骸的关卡实体（仅用引擎原单位自带的 unit_path，绝不编造路径）
	local function recover_wrecked_level_unit(lid)
		if not R.wrecked_level_ids[lid] then
			return
		end
		local info = R.level_orig_info[lid]
		local spawner = R.spawner
		if not info or not spawner then
			R.wrecked_level_ids[lid] = nil
			return
		end
		if CFG.WRECK_RECOVERY_MODE ~= "clone" then
			R.wrecked_level_ids[lid] = nil
			return
		end
		-- 确认该 unit_path 确实在原版单位路径表或资源中有效，且原位置完整
		local upath = info.unit_path
		if raw_type(upath) ~= "string" or upath == "" or not info.pos or not info.rot then
			log_msg("关卡残骸无法克隆恢复（无有效 unit_path），降级保留 HUD 状态: id=" .. tostring(lid), "WARN")
			R.wrecked_level_ids[lid] = nil
			return
		end
		local world = spawner.world_proxy and spawner.world_proxy:get_world()
		if not world then return end

		-- 检查该 unit_path 是否确实在 spawner.unit_paths 或已加载资源表中，避免触发 C++ assert
		local known_valid = false
		if raw_type(spawner.unit_paths) == "table" then
			for _, p in pairs(spawner.unit_paths) do
				if p == upath then
					known_valid = true
					break
				end
			end
		end
		if not known_valid then
			log_msg("关卡残骸 unit_path 不在可安全 spawn 列表中，降级保留 HUD 状态: id=" .. tostring(lid) .. " path=" .. tostring(upath), "WARN")
			R.wrecked_level_ids[lid] = nil
			return
		end

		local old_unit = spawner.level_id_to_unit[lid]
		local ok_sp, clone = pcall(
			World.spawn_unit,
			world,
			upath,
			Vector3(info.pos[1], info.pos[2], info.pos[3]),
			Quaternion.from_elements(info.rot[1], info.rot[2], info.rot[3], info.rot[4])
		)
		if ok_sp and clone and Unit.alive(clone) then
			if old_unit and Unit.alive(old_unit) then
				pcall(Unit.set_unit_visibility, old_unit, false)
				if Unit.disable_physics then
					pcall(Unit.disable_physics, old_unit)
				end
				pcall(Unit.set_local_position, old_unit, 0, Vector3(info.pos[1], info.pos[2], CFG.HIDE_Z))
			end
			spawner.level_id_to_unit[lid] = clone
			if raw_type(spawner.unit_to_level_id) == "table" then
				spawner.unit_to_level_id[clone] = lid
			end
			R.level_unit_to_id[clone] = lid
			if info.level then
				R.unit_level_override[clone] = info.level
			end
			R.wrecked_level_ids[lid] = nil
			R.hidden_level_ids[lid] = nil
			log_msg("关卡残骸克隆恢复成功: id=" .. tostring(lid) .. " path=" .. tostring(upath), "INFO")
		else
			log_msg("关卡残骸克隆失败，降级保留 HUD 状态: id=" .. tostring(lid) .. " err=" .. tostring(clone), "WARN")
			R.wrecked_level_ids[lid] = nil
		end
	end

	-- -------------------------------------------------------------------------
	-- 清理回放状态与异常安全退回飞船
	-- -------------------------------------------------------------------------
	local function cleanup_replay_state(keep_fake_lobby_until_menu)
		if R.player then
			pcall(R.player.close, R.player)
			R.player = nil
		end
		if R.nrec then
			pcall(R.nrec.close, R.nrec)
			R.nrec = nil
		end
		R.vsession = nil
		R.state_game = nil
		R.router = nil
		R.spawner = nil
		R.in_game = false
		R.has_faded_in = false
		R.fade_in_timer = 0
		R.level_orig_info = {}
		R.level_unit_to_id = {}
		R.hidden_level_ids = {}
		R.wrecked_level_ids = {}
		R.unit_level_override = {}
		R.active = false
		if not keep_fake_lobby_until_menu then
			R.lobby_fake = false
			R.exiting = false
		end
	end

	local function exit_replay_to_ship(reason)
		if R.exiting then return end
		R.exiting = true
		log_msg("退出回放返回飞船（原因: " .. tostring(reason or "user") .. "）", "INFO")
		-- 保留 lobby_fake 直到 StateGame.on_exit 完成，避免 on_exit 清空真实大厅数据
		local sm = Boot and Boot.state_machine
		if sm and sm.change_state then
			local ok, err = pcall(sm.change_state, sm, "transition", { wanted_state = "menu" })
			if not ok then
				log_msg("切回飞船失败: " .. tostring(err), "ERROR")
				cleanup_replay_state(false)
			end
		else
			cleanup_replay_state(false)
		end
	end

	local function abort_replay(err)
		log_msg("回放运行出错，自动止损返回飞船: " .. tostring(err), "ERROR")
		exit_replay_to_ship("error: " .. tostring(err))
	end

	-- -------------------------------------------------------------------------
	-- 镜头辅助：获取目标玩家位置 / 瞬移对齐镜头
	-- -------------------------------------------------------------------------
	local function find_player_avatar_by_slot(slot_idx)
		local sg = R.state_game
		if not sg then return nil end
		local players = sg.players
		if raw_type(players) == "table" then
			local pinfo = players[slot_idx]
			if pinfo and pinfo.player_go and pinfo.player_go:exists() then
				local av = pinfo.player_go:get("avatar_unit")
				if av and Unit.alive(av) then
					return av
				end
			end
		end
		return nil
	end

	local function get_preferred_camera_pos(fallback_kf_pos)
		local sg = R.state_game
		if R.cam_mode >= 1 and R.cam_mode <= 4 then
			local av = find_player_avatar_by_slot(R.cam_mode)
			if av and Unit.alive(av) then
				local ok, p = pcall(Unit.world_position, av, 0)
				if ok and p then
					local x, y = Vector3.to_elements(p)
					return x, y
				end
			end
		end
		if sg and sg.entity_manager then
			local ok, chars = pcall(sg.entity_manager.get_slave_entities, sg.entity_manager, "character")
			if ok and raw_type(chars) == "table" then
				local sx, sy, cnt = 0, 0, 0
				for unit in pairs(chars) do
					if Unit.alive(unit) then
						local ok_p, p = pcall(Unit.world_position, unit, 0)
						if ok_p and p then
							local x, y = Vector3.to_elements(p)
							sx = sx + x
							sy = sy + y
							cnt = cnt + 1
						end
					end
				end
				if cnt > 0 then
					return sx / cnt, sy / cnt
				end
			end
		end
		if fallback_kf_pos and raw_type(fallback_kf_pos) == "table" then
			return fallback_kf_pos.x or 0, fallback_kf_pos.y or 0
		end
		return nil, nil
	end

	local function snap_camera_now(fallback_kf_pos)
		local cm = rawget(_G, "CameraManager")
		if not cm or not cm.set_position then return end
		local x, y = get_preferred_camera_pos(fallback_kf_pos)
		if x and y then
			local z = rawget(_G, "IS_PSVITA") and CFG.CAMERA_VITA_Z or CFG.CAMERA_DEFAULT_Z
			pcall(cm.set_position, cm, Vector3(x, y, z))
		end
	end

	local function update_cam_label()
		if R.cam_mode == 0 then
			R.cam_label = "ALL"
		else
			local label = "P" .. tostring(R.cam_mode)
			if R.nrec and R.nrec.roster then
				for i = 1, #R.nrec.roster do
					local rp = R.nrec.roster[i]
					if rp.slot_index == R.cam_mode and rp.name and rp.name ~= "" then
						label = label .. ":" .. ssub(rp.name, 1, 10)
						break
					end
				end
			end
			R.cam_label = label
		end
	end

	-- -------------------------------------------------------------------------
	-- 构建回放适配器（连接纯 Lua ReplayPlayer 与 HD1 3D 世界）
	-- -------------------------------------------------------------------------
	local function dispatch_rpc_to_receiver(rname, sender, args, arg_count)
		local router = R.router
		if not router or not router.receiver then return end
		local fn = router.receiver[rname]
		if raw_type(fn) ~= "function" then
			return
		end
		local n = arg_count or #args
		if n == 0 then
			local ok, err = pcall(fn, router.receiver, sender)
			if not ok then log_msg("RPC 执行异常(" .. tostring(rname) .. "): " .. tostring(err), "WARN") end
			return
		end
		local margs = {}
		for i = 1, n do
			margs[i] = materialize_engine_value(args[i])
		end
		local ok, err = pcall(fn, router.receiver, sender, unpack_fn(margs, 1, n))
		if not ok then
			log_msg("RPC 执行异常(" .. tostring(rname) .. "): " .. tostring(err), "WARN")
		end
	end

	-- 2026-11-27 实测修：任务交互物件（发射平台、终端等）的 slave 建好后卡在 waiting_for_sync，
	-- 要等房主发 rpc_on_game_object_sync_received（原版 StateGame 在队友同步完成后发）。
	-- 单人录像里房主没有队友，录不到这句，所以回放里补发：发现有物件在等，就以它的主人名义发一次。
	local function replay_release_waiting_objectives()
		local sg = R.state_game
		local em = sg and sg.entity_manager
		if not em or not em.get_slave_entities then return end
		local ok, slaves = pcall(em.get_slave_entities, em, "objective_interact_object")
		if not ok or raw_type(slaves) ~= "table" then return end
		local senders
		for unit, ext in pairs(slaves) do
			local st = raw_type(ext) == "table" and ext.state
			if st and st.waiting_for_sync and Unit.alive(unit) then
				local ok_o, owner = pcall(EntityAux.owner, unit)
				if ok_o and owner ~= nil then
					senders = senders or {}
					senders[owner] = true
				end
			end
		end
		if senders then
			for owner in pairs(senders) do
				dispatch_rpc_to_receiver("rpc_on_game_object_sync_received", owner, {}, 0)
			end
			if not R.logged_objective_release then
				R.logged_objective_release = true
				log_msg("补发任务物件同步完成信号（单人录像里没有）", "INFO")
			end
		end
	end

	local function build_runtime_adapter()
		return {
			on_go_created = function(go_id, owner_peer, _kind, _go_type)
				local router = R.router
				if router and router.receiver and router.receiver.game_object_created then
					local ok, err = pcall(router.receiver.game_object_created, router.receiver, go_id, owner_peer)
					if not ok then
						log_msg("game_object_created 异常 go_id=" .. tostring(go_id) .. ": " .. tostring(err), "WARN")
					end
				end
			end,
			on_go_destroyed = function(go_id, destroyer_peer)
				local router = R.router
				if router and router.receiver and router.receiver.game_object_destroyed then
					local ok, err = pcall(router.receiver.game_object_destroyed, router.receiver, go_id, destroyer_peer)
					if not ok then
						log_msg("game_object_destroyed 异常 go_id=" .. tostring(go_id) .. ": " .. tostring(err), "WARN")
					end
				end
			end,
			on_rpc = function(rname, sender, args, arg_count)
				dispatch_rpc_to_receiver(rname, sender, args, arg_count)
			end,
			on_mission_done = function(completed, _sender)
				log_msg("回放收到任务结束信号: " .. (completed and "任务完成" or "任务失败") .. "（已拦截结算跳转，可继续拖进度条）", "INFO")
			end,
			on_sync_deleted_level = function(lid)
				hide_level_unit_by_id(lid)
			end,
			on_restore_level = function(lid)
				restore_level_unit_by_id(lid)
			end,
			on_recover_wrecked_level = function(lid)
				recover_wrecked_level_unit(lid)
			end,
			is_unit_dead_for_revive = function(gid)
				local sg = R.state_game
				local es = sg and sg.entity_storage
				if not es then return false end
				local unit = es:unit(gid)
				if not unit or not Unit.alive(unit) then return true end
				if EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "health") then
					local ok, hst = pcall(EntityAux.state, unit, "health")
					if ok and raw_type(hst) == "table" and hst.is_dead then
						return true
					end
				end
				return false
			end,
			is_level_wrecked = function(lid)
				return R.wrecked_level_ids[lid] == true
			end,
			on_unit_pose_snap = function(gid, pos_shadow, rot_shadow)
				local sg = R.state_game
				local es = sg and sg.entity_storage
				if not es then return end
				local unit = es:unit(gid)
				if not unit or not Unit.alive(unit) then return end
				if pos_shadow and raw_type(pos_shadow) == "table" and pos_shadow._nt == "v3" then
					pcall(Unit.set_local_position, unit, 0, Vector3(pos_shadow.x, pos_shadow.y, pos_shadow.z))
				end
				if rot_shadow and raw_type(rot_shadow) == "table" and rot_shadow._nt == "q" then
					pcall(Unit.set_local_rotation, unit, 0, Quaternion.from_elements(rot_shadow.x, rot_shadow.y, rot_shadow.z, rot_shadow.w))
				end
			end,
			on_prepare_seek = function(_target_ms, _kf_ms)
				local sg = R.state_game
				if not sg then return end
				-- 清理腐烂尸体定时器，避免旧实体残留回调
				if sg.decay_manager and raw_type(sg.decay_manager.units) == "table" then
					for u in pairs(sg.decay_manager.units) do
						sg.decay_manager.units[u] = nil
					end
				end
				-- 重置任务管理器横幅和完成态（随后由目标时刻对象与 Section 2 重新同步）
				local mm = sg.mission_manager
				if mm then
					mm.objectives_done_info = {}
					mm.objective_done_display_state = 0
					mm.objective_done_display_timer = 0
					mm.is_extracting = false
					mm.extraction_done = false
					mm.mission_completed = false
					mm.all_objectives_done = false
					mm.found_hidden_objectives = {}
				end
				-- 若之前进入过 game_over / fade_out，立刻恢复画面
				sg.wants_exit = false
				sg.game_state = "ingame"
				if sg.fade_manager then
					sg.fade_manager:set_fade_level(0)
				end
				R.has_faded_in = true
			end,
			on_finish_seek = function(target_ms, camera_pos, _outcome)
				R.post_seek_nudge_frames = 2 -- 【暂定】暂停态拖进度条后给 2 帧微步进让新单位完成组件注册与位姿渲染
				snap_camera_now(camera_pos)
				log_msg(sformat("Seek 完成 -> %.2fs (objs=%d)", target_ms / 1000, R.vsession and (function()
					local c = 0
					for _ in pairs(R.vsession.objects) do c = c + 1 end
					return c
				end)() or 0), "INFO")
			end,
		}
	end

	-- -------------------------------------------------------------------------
	-- 从飞船大厅进入回放（单人安全底线 + StateMissionStart 参数组装）
	-- -------------------------------------------------------------------------
	local function check_solo_safety_floor(menu_state)
		if not menu_state then
			return false, "无 StateMenu 实例"
		end
		if not menu_state.is_server then
			return false, "非本地飞船房主（可能已加入他人房间）"
		end
		local ms = menu_state.menu_state
		if ms ~= nil and ms ~= CFG.MENU_STATE_INVALID and ms ~= CFG.MENU_STATE_HOST_IN_CAMPAIGN then
			return false, "飞船正处于选装/发车流程中 (menu_state=" .. tostring(ms) .. ")"
		end
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = ng and ng.lobby
		if lobby and lobby.num_members then
			local ok_m, num_m = pcall(lobby.num_members, lobby)
			if ok_m and raw_type(num_m) == "number" and num_m > 1 then
				return false, "当前真实大厅有其他成员 (num_members=" .. tostring(num_m) .. ")"
			end
		end
		if menu_state.get_active_players then
			local ok_p, plist = pcall(menu_state.get_active_players, menu_state)
			if ok_p and raw_type(plist) == "table" then
				for i = 1, #plist do
					local p = plist[i]
					if raw_type(p) == "table" and not p.owned then
						return false, "检测到远端真人队友在飞船上"
					end
				end
			end
		end
		return true
	end

	local function build_mission_start_active_players(nrec, map_peer)
		local out = {}
		local src = nrec.roster
		if not src or #src == 0 then
			src = nrec.header.initial_players or {}
		end
		for i = 1, #src do
			local p = src[i]
			out[#out + 1] = {
				player_index = p.slot_index or i,
				owned = false, -- 关键：绝不标为本地拥有，防止触发本地角色生成
				peer_id = map_peer(p.peer_id or p.owner_peer),
				xp = p.xp or 0,
				name = (p.name and p.name ~= "") and p.name or ("Player " .. tostring(p.slot_index or i)),
				using_random_loadout = p.using_random_loadout and true or false,
				pad_number = 0,
			}
		end
		return out
	end

	local function try_start_replay_from_menu(nrec_path)
		local sm = Boot and Boot.state_machine
		if not sm or sm:get_current_state_name() ~= "menu" then
			return
		end
		local menu_state = sm:get_current_state()
		local safe, reason = check_solo_safety_floor(menu_state)
		if not safe then
			log_msg("安全底线拦截回放启动：" .. tostring(reason), "WARN")
			return
		end

		ensure_schema_loaded()
		local nrec, err = NrecFile.open(nrec_path)
		if not nrec then
			log_msg("打开录像失败 (" .. tostring(nrec_path) .. "): " .. tostring(err), "ERROR")
			R.consumed_trigger_path = nrec_path
			return
		end

		local real_peer = (Network and Network.peer_id and Network.peer_id()) and tostring(Network.peer_id()) or "__local_spectator__"
		local player = ReplayPlayer.new(nrec, {
			real_my_peer = real_peer,
			fields_arrays = R.fields_arrays,
			field_types = R.field_types,
			materialize = materialize_engine_value,
			default_for_type = default_engine_value_for_type,
			adapter = build_runtime_adapter(),
		})

		local hdr = nrec.header
		local active_players = build_mission_start_active_players(nrec, player.map_peer)
		-- 关键：.nrec 里 provinggrounds_seed == 0 表示普通关卡，必须转 nil（Lua 中 0 为真！）
		local pg_seed = (hdr.provinggrounds_seed and hdr.provinggrounds_seed ~= 0) and hdr.provinggrounds_seed or nil

		R.nrec = nrec
		R.player = player
		R.vsession = player.vsession
		R.active = true
		R.lobby_fake = true
		R.in_game = false
		R.exiting = false
		R.has_faded_in = false
		R.fade_in_timer = 0
		R.cam_mode = 0
		update_cam_label()
		R.consumed_trigger_path = nrec_path

		log_msg(sformat(
			"启动回放: %s | seed=%d pg=%s dur=%.1fs kfs=%d roster=%d footer=%s",
			tostring(nrec_path),
			hdr.mission_seed or 0,
			tostring(pg_seed),
			(nrec.duration_ms or 0) / 1000,
			#nrec.kf_index,
			#active_players,
			tostring(nrec.has_footer)
		), "INFO")

		local params = {
			wanted_state = "mission_start",
			mission_seed = hdr.mission_seed,
			provinggrounds_seed = pg_seed,
			planet_name = (hdr.planet_name and hdr.planet_name ~= "") and hdr.planet_name or "planet_super_earth",
			planet_region = hdr.planet_region or 1,
			planet_reward = hdr.planet_reward or 0,
			is_last_mission = hdr.is_last_mission and true or false,
			is_training = hdr.is_training and true or false,
			active_players = active_players,
			reserved_slots = {},
			game_id = hdr.game_id or "",
			host_name = (#active_players > 0 and active_players[1].name) or "REPLAY",
		}

		local ok_c, err_c = pcall(sm.change_state, sm, "transition", params)
		if not ok_c then
			log_msg("切入 StateMissionStart 失败: " .. tostring(err_c), "ERROR")
			cleanup_replay_state(false)
		end
	end

	-- -------------------------------------------------------------------------
	-- 快捷键输入与命令文件轮询（netplay-cmd.txt）
	-- -------------------------------------------------------------------------
	local function resolve_key_idx(candidates)
		local kb = rawget(_G, "Keyboard")
		if not kb or not kb.button_index then return nil end
		for i = 1, #candidates do
			local ok, idx = pcall(kb.button_index, candidates[i])
			if ok and raw_type(idx) == "number" and idx >= 0 then
				return idx
			end
		end
		return nil
	end

	local function ensure_keys_resolved()
		if R.keys then return R.keys end
		-- 兼容 Bitsquid 小键盘键名格式（lua__utility__input_utility.lua:420）
		local function np(d)
			return resolve_key_idx({ "numpad " .. d, "num " .. d, "numpad_" .. d, "kp_" .. d })
		end
		R.keys = {
			pause = np("5"),
			back_10 = np("4"),
			fwd_10 = np("6"),
			back_60 = np("1"),
			fwd_60 = np("3"),
			slower = np("7"),
			faster = np("9"),
			cam_next = np("0"),
			cam_alt = np("8"),
			esc = resolve_key_idx({ "esc", "escape" }),
		}
		log_msg(sformat(
			"快捷键索引解析完成: pause=%s -10s=%s +10s=%s -60s=%s +60s=%s slow=%s fast=%s cam=%s esc=%s",
			tostring(R.keys.pause), tostring(R.keys.back_10), tostring(R.keys.fwd_10),
			tostring(R.keys.back_60), tostring(R.keys.fwd_60),
			tostring(R.keys.slower), tostring(R.keys.faster),
			tostring(R.keys.cam_next), tostring(R.keys.esc)
		), "INFO")
		return R.keys
	end

	local function key_pressed(idx)
		if not idx then return false end
		local kb = rawget(_G, "Keyboard")
		if not kb or not kb.pressed then return false end
		local ok, v = pcall(kb.pressed, idx)
		return ok and (v == true or (raw_type(v) == "number" and v > 0))
	end

	local function handle_replay_keyboard()
		local p = R.player
		if not p then return end
		local k = ensure_keys_resolved()

		if key_pressed(k.esc) then
			exit_replay_to_ship("ESC")
			return
		end
		if key_pressed(k.pause) then
			if p.ended then
				p:seek(0)
				p.paused = false
			else
				p.paused = not p.paused
			end
			log_msg(p.paused and "回放已暂停" or "回放继续播放", "INFO")
		end
		if key_pressed(k.back_10) then
			p:seek(p.time_ms - CFG.SEEK_STEP_SMALL_MS)
		elseif key_pressed(k.fwd_10) then
			p:seek(p.time_ms + CFG.SEEK_STEP_SMALL_MS)
		elseif key_pressed(k.back_60) then
			p:seek(p.time_ms - CFG.SEEK_STEP_LARGE_MS)
		elseif key_pressed(k.fwd_60) then
			p:seek(p.time_ms + CFG.SEEK_STEP_LARGE_MS)
		end
		if key_pressed(k.slower) then
			local sp = p:step_speed(-1)
			log_msg(sformat("回放倍速 -> %.2fx", sp), "INFO")
		elseif key_pressed(k.faster) then
			local sp = p:step_speed(1)
			log_msg(sformat("回放倍速 -> %.2fx", sp), "INFO")
		end
		if key_pressed(k.cam_next) or key_pressed(k.cam_alt) then
			R.cam_mode = (R.cam_mode + 1) % 5
			update_cam_label()
			snap_camera_now(p.last_camera_pos)
			log_msg("回放镜头切换 -> " .. R.cam_label, "INFO")
		end
	end

	local function poll_command_file()
		local dir = hellbox_dir()
		if not dir then return end
		local cpath = dir .. "netplay-cmd.txt"
		local f = io.open(cpath, "rb")
		if not f then return end
		local content = f:read("*a")
		f:close()
		if not content or content == "" then return end

		-- 消费命令文件（优先删除，失败则截断清空）
		local removed = pcall(os.remove, cpath)
		if not removed then
			local wf = io.open(cpath, "wb")
			if wf then wf:close() end
		end

		local p = R.player
		if not p then return end

		for line in string.gmatch(content, "[^\r\n]+") do
			local cmd = trim_line(line)
			if cmd ~= "" and ssub(cmd, 1, 1) ~= "#" then
				local low = string.lower(cmd)
				local seek_arg = smatch(low, "^seek%s+([%-%d%.]+)")
				local speed_arg = smatch(low, "^speed%s+([%d%.]+)")
				local cam_arg = smatch(low, "^cam%s+(%S+)")
				if seek_arg then
					local sec = tonumber(seek_arg)
					if sec then
						p:seek(sec * 1000)
					end
				elseif low == "pause" then
					p.paused = true
				elseif low == "resume" or low == "play" then
					if p.ended then p:seek(0) end
					p.paused = false
				elseif low == "toggle" then
					p.paused = not p.paused
				elseif speed_arg then
					local sp = tonumber(speed_arg)
					if sp then
						p:set_speed(sp)
						log_msg(sformat("命令设定倍速 -> %.2fx", p.speed), "INFO")
					end
				elseif cam_arg then
					if cam_arg == "all" or cam_arg == "0" then
						R.cam_mode = 0
					else
						local slot = tonumber(smatch(cam_arg, "(%d+)"))
						if slot and slot >= 1 and slot <= 4 then
							R.cam_mode = slot
						end
					end
					update_cam_label()
					snap_camera_now(p.last_camera_pos)
					log_msg("命令切换镜头 -> " .. R.cam_label, "INFO")
				elseif low == "stop" or low == "exit" then
					exit_replay_to_ship("cmd:stop")
					return
				end
			end
		end
	end

	-- -------------------------------------------------------------------------
	-- 屏幕角落 HUD 显示（复用 hellbox_dh.lua 已验证的 hd_gui 文本绘制模式）
	-- -------------------------------------------------------------------------
	local function format_mmss(ms)
		local total_s = floor(mmax(0, ms or 0) / 1000)
		local m = floor(total_s / 60)
		local s = total_s % 60
		return sformat("%02d:%02d", m, s)
	end

	local function draw_replay_hud(hud_inst)
		local p = R.player
		if not p or not hud_inst then return end
		local gui = hud_inst.hd_gui
		if not gui or not gui.text then return end

		local status_tag = p.ended and "END" or (p.paused and "PAUSED" or "PLAY")
		local line1 = sformat(
			"REPLAY  %s / %s  |  %.2fx [%s]  |  CAM: %s",
			format_mmss(p.time_ms),
			format_mmss(p.duration_ms),
			p.speed,
			status_tag,
			R.cam_label
		)
		if p.mission_outcome == "COMPLETED" then
			line1 = line1 .. "  |  MISSION COMPLETE"
		elseif p.mission_outcome == "FAILED" then
			line1 = line1 .. "  |  MISSION FAILED"
		end
		local line2 = "Num5:Pause  Num4/6:+-10s  Num1/3:+-60s  Num7/9:Speed  Num0:Cam  ESC:Exit"

		pcall(function()
			gui:set_ignore_position_scale(true)
			gui:move(Vector3.zero())
			gui:set_current_font("body")
			local h = (gui.screen_resolution and gui.screen_resolution.height) or 1080
			local x = 24
			local y1 = h - 36
			local y2 = h - 58
			-- 半透明阴影底字 + 亮色前景（清晰易读，不依赖自定义贴图）
			gui:text(line1, Vector3(x + 1, y1 - 1, CFG.HUD_LAYER), Color(200, 0, 0, 0))
			gui:text(line1, Vector3(x, y1, CFG.HUD_LAYER + 1), Color(255, 255, 225, 95))
			gui:text(line2, Vector3(x + 1, y2 - 1, CFG.HUD_LAYER), Color(160, 0, 0, 0))
			gui:text(line2, Vector3(x, y2, CFG.HUD_LAYER + 1), Color(210, 210, 220, 230))
			gui:set_ignore_position_scale(false)
		end)
	end

	-- -------------------------------------------------------------------------
	-- 基础层挂钩（Foundation 类 + _G.GameSession + Unit.level）
	-- 所有钩子首行判断 R.active，未启用回放时 0 开销直通
	-- -------------------------------------------------------------------------
	local function hook_foundation()
		if R.hooked.foundation then return end
		R.hooked.foundation = true

		-- 1. _G.GameSession 动态调用全量转发到 VirtualGameSession
		local gs = rawget(_G, "GameSession")
		if raw_type(gs) == "table" then
			local gs_methods = {
				"in_session", "game_session_host", "other_peers", "synchronized_peers", "peers",
				"host_error", "broken_connection", "wants_to_leave", "leave", "shutdown_game_session_host",
				"make_game_session_host", "game_object_exists", "game_object_type", "game_object_is_type",
				"game_object_owned", "game_object_owner", "objects_owned_by",
				"game_object_field", "game_object_field_batched",
				"set_game_object_field", "create_game_object", "destroy_game_object", "migrate_game_object",
			}
			for i = 1, #gs_methods do
				local mname = gs_methods[i]
				local orig = gs[mname]
				if raw_type(orig) == "function" then
					gs[mname] = function(session, ...)
						if R.active and session == R.vsession then
							return session[mname](session, ...)
						end
						return orig(session, ...)
					end
				end
			end
		end

		-- 2. EntityAux（foundation__lua__entity__entity_aux.lua:4-5 本地缓存了 game_object_owned/owner）
		local ea = rawget(_G, "EntityAux")
		if raw_type(ea) == "table" then
			local orig_owned = ea.owned
			if raw_type(orig_owned) == "function" then
				ea.owned = function(unit)
					if R.active and R.vsession then return false end
					return orig_owned(unit)
				end
			end
			local orig_owned_gid = ea.owned_go_id
			if raw_type(orig_owned_gid) == "function" then
				ea.owned_go_id = function(go_id)
					if R.active and R.vsession then return false end
					return orig_owned_gid(go_id)
				end
			end
			local orig_owner = ea.owner
			if raw_type(orig_owner) == "function" then
				ea.owner = function(unit)
					if R.active and R.vsession then
						local gid = ea.go_id and ea.go_id(unit)
						return R.vsession:game_object_owner(gid)
					end
					return orig_owner(unit)
				end
			end
			local orig_owner_gid = ea.owner_go_id
			if raw_type(orig_owner_gid) == "function" then
				ea.owner_go_id = function(go_id)
					if R.active and R.vsession then
						return R.vsession:game_object_owner(go_id)
					end
					return orig_owner_gid(go_id)
				end
			end
		end

		-- 3. EntitySpawner（foundation__lua__entity__entity_spawner.lua:17-19 本地缓存了 create/field/type）
		local esp = rawget(_G, "EntitySpawner")
		if raw_type(esp) == "table" then
			local orig_get_type = esp.get_game_object_entity_type
			if raw_type(orig_get_type) == "function" then
				esp.get_game_object_entity_type = function(self, go_id)
					if not R.active or self.network_session ~= R.vsession then
						return orig_get_type(self, go_id)
					end
					-- 2026-11-27 实测修：EntitySpawner 没有 game_object_types 字段（原版查
					-- network_object_info_lookup[数字索引]）；录像里 go_type 是名字，
					-- 按 network_object_types（实体类别 -> 名字列表）反查。
					local go_type = R.vsession:game_object_type(go_id)
					if go_type == nil then
						return nil
					end
					local rev = rawget(self, "_hb_netplay_type_rev")
					if not rev then
						rev = {}
						local nots = self.network_object_types
						if raw_type(nots) == "table" then
							for et, names in pairs(nots) do
								if raw_type(names) == "table" then
									for _, nm in ipairs(names) do
										rev[nm] = et
									end
								end
							end
						end
						rawset(self, "_hb_netplay_type_rev", rev)
					end
					local etype = rev[go_type]
					if etype == nil and raw_type(go_type) == "number" then
						local lk = self.network_object_info_lookup
						local info = lk and lk[go_type]
						if info then
							return info.object_type, info.entity_type
						end
					end
					if etype then
						return go_type, etype
					end
					return nil
				end
			end

			local orig_mirror = esp.mirror_entity
			if raw_type(orig_mirror) == "function" then
				esp.mirror_entity = function(self, go_id, creator_id, entity_type)
					if not R.active or self.network_session ~= R.vsession then
						return orig_mirror(self, go_id, creator_id, entity_type)
					end
					local vs = R.vsession
					local unit
					if entity_type == "level" then
						local lid = vs:game_object_field(go_id, "identifier")
						if lid and R.hidden_level_ids[lid] then
							restore_level_unit_by_id(lid)
						end
						unit = lid and self.level_id_to_unit[lid]
						if not unit or not Unit.alive(unit) then
							log_msg("mirror_entity(level) 跳过无效关卡单位 go_id=" .. tostring(go_id) .. " id=" .. tostring(lid), "WARN")
							return
						end
					elseif entity_type == "dynamic" then
						local up_id = vs:game_object_field(go_id, "unit_path")
						local upath = up_id and self.unit_paths[up_id]
						if not upath then
							log_msg("mirror_entity(dynamic) 跳过未知 unit_path go_id=" .. tostring(go_id) .. " up_id=" .. tostring(up_id), "WARN")
							return
						end
						local world = self.world_proxy:get_world()
						unit = self.spawn_mirror_unit(world, upath, vs, go_id)
					elseif entity_type == "parented" then
						local parent_gid = vs:game_object_field(go_id, "parent_go_id")
						local up_id = vs:game_object_field(go_id, "unit_path")
						local upath = up_id and self.unit_paths[up_id]
						if not upath then
							log_msg("mirror_entity(parented) 跳过未知 unit_path go_id=" .. tostring(go_id) .. " up_id=" .. tostring(up_id), "WARN")
							return
						end
						unit = parent_gid and self.dummy_entities[parent_gid]
						if unit then
							self.dummy_entities[parent_gid] = nil
						else
							local world = self.world_proxy:get_world()
							unit = self.spawn_mirror_unit(world, upath, vs, go_id)
						end
					else
						log_msg("mirror_entity 未知实体类别: " .. tostring(entity_type), "WARN")
						return
					end

					if not unit or not Unit.alive(unit) then
						return
					end
					local upath_data = Unit.get_data(unit, "unit_path")
					self.entity_storage:add(unit, go_id)
					self.entity_manager:add_slaves(unit, upath_data)
					EntityAux.check_interface_cache(unit, upath_data)
					self.entity_manager:set_go_id(unit, go_id, upath_data)
					local lookup = self.network_object_lookup[upath_data]
					local go_type_name = lookup and (entity_type == "level" and lookup.level or (entity_type == "dynamic" and lookup.dynamic or lookup.parented))
						or vs:game_object_type(go_id)
					self.entity_manager:set_go_type(unit, go_type_name)
					self.entity_manager:setup_slaves(unit, nil, go_id, upath_data)
					self.entity_manager:register_remote_entity(unit, go_id, upath_data)
					self:trigger_on_entity_registered(unit, false)
				end
			end

			-- 关卡实体"藏不删"：拦截 _destroy_entity，对关卡实体设 skip_world_destroy=true 并隐藏
			local orig_destroy = esp._destroy_entity
			if raw_type(orig_destroy) == "function" then
				esp._destroy_entity = function(self, unit, skip_world_destroy, destroy_go)
					if not R.active then
						return orig_destroy(self, unit, skip_world_destroy, destroy_go)
					end
					local lid = unit and R.level_unit_to_id[unit]
					if lid then
						-- 注销组件但不 World.destroy_unit，改为隐藏移出视野
						local r1, r2 = orig_destroy(self, unit, true, false)
						hide_level_unit_by_id(lid)
						return r1, r2
					end
					return orig_destroy(self, unit, skip_world_destroy, false)
				end
			end

			-- 拦截回放中非预期的主动创建/销毁实体调用
			local orig_despawn = esp.despawn_entity
			if raw_type(orig_despawn) == "function" then
				esp.despawn_entity = function(self, unit, skip_world_destroy)
					if R.active then
						return
					end
					return orig_despawn(self, unit, skip_world_destroy)
				end
			end
			local orig_create_go = esp.create_entity_game_object
			if raw_type(orig_create_go) == "function" then
				esp.create_entity_game_object = function(self, ...)
					if R.active then return CFG.INVALID_GO_ID end
					return orig_create_go(self, ...)
				end
			end
			local orig_create_lgo = esp.create_level_entity_game_object
			if raw_type(orig_create_lgo) == "function" then
				esp.create_level_entity_game_object = function(self, ...)
					if R.active then return CFG.INVALID_GO_ID end
					return orig_create_lgo(self, ...)
				end
			end
		end

		-- 4. GameObjectFieldsReplicator（foundation__lua__component__game_object_fields_replicator.lua:1-2 本地缓存）
		local gofr = rawget(_G, "GameObjectFieldsReplicator")
		if raw_type(gofr) == "table" then
			local orig_read = gofr.read_fields
			if raw_type(orig_read) == "function" then
				gofr.read_fields = function(self, ctx)
					if not R.active or self.network_session ~= R.vsession then
						return orig_read(self, ctx)
					end
					local conv_ctx = self.conversion_context
					local vs = self.network_session
					local go_id = ctx.go_id
					local state = ctx.state
					local nfields = ctx.network_fields
					if not go_id or not state or not nfields then return end
					for i = 1, #nfields do
						local fdef = nfields[i]
						local fname = fdef.name
						local val = vs:game_object_field(go_id, fname)
						if val ~= nil then
							if fdef.read then
								state[fname] = fdef.read(val, conv_ctx, state[fname])
							else
								state[fname] = val
							end
						end
					end
				end
			end

			local orig_write = gofr.write_fields
			if raw_type(orig_write) == "function" then
				gofr.write_fields = function(self, ctx)
					if R.active and self.network_session == R.vsession then
						return
					end
					return orig_write(self, ctx)
				end
			end
		end

		-- 5. NetworkSessionHandler：接管会话创建、收包驱动、发包与销毁
		local nsh = rawget(_G, "NetworkSessionHandler")
		if raw_type(nsh) == "table" then
			local orig_nsh_init = nsh.init
			if raw_type(orig_nsh_init) == "function" then
				nsh.init = function(self, network_router, event_delegate)
					if not R.active or not R.vsession then
						return orig_nsh_init(self, network_router, event_delegate)
					end
					self.session = R.vsession
					EntityAux.set_network_session(self.session)
					self.event_delegate = event_delegate
					self.network_router = network_router
					self.my_id = (Network and Network.peer_id and Network.peer_id()) or "__local_spectator__"
					self.fatal_error = false
					self.host_error = false
					self.other_peers = {}
					self.state = "pending_client_connect"
					self.pending_timer = 0
					self.remove_peer_policy = NetworkSessionHandler.POLICY_HOST
					self.network_router:set_synchronized_peers(R.vsession:synchronized_peers())
					self.network_router:register(self, "rpc_migrate_game_object")
					R.router = network_router
				end
			end

			local orig_nsh_recv = nsh.update_receive
			if raw_type(orig_nsh_recv) == "function" then
				nsh.update_receive = function(self, dt)
					if not R.active or self.session ~= R.vsession then
						return orig_nsh_recv(self, dt)
					end
					-- 排空真实网络队列到空 receiver，绝不让真实网络包进入回放 StateGame
					if Network and Network.update_receive then
						pcall(Network.update_receive, dt, R.dummy_receiver)
					end
					self.network_router:set_synchronized_peers(R.vsession:synchronized_peers())
					if self.state == "pending_client_connect" then
						self.event_delegate:trigger("on_added_to_session")
						self.state = "connected"
					end
					-- 在 StateGame 中按真实未缩放 dt 推进回放时钟（避免与 StateGame.pre_update 的 speed 缩放二次相乘）
					if R.in_game and R.player and not R.exiting then
						local feed_dt = (raw_type(R.real_dt) == "number" and R.real_dt >= 0) and R.real_dt or dt
						local ok, err = pcall(function()
							if not R.initial_pump_done then
								R.initial_pump_done = true
								R.player:pump_until(0)
							end
							R.player:step(feed_dt)
						end)
						if not ok then
							abort_replay(err)
						end
					end
				end
			end

			local orig_nsh_tx = nsh.update_transmit
			if raw_type(orig_nsh_tx) == "function" then
				nsh.update_transmit = function(self, ...)
					if R.active and self.session == R.vsession then
						return
					end
					return orig_nsh_tx(self, ...)
				end
			end

			local orig_nsh_destroy = nsh.destroy
			if raw_type(orig_nsh_destroy) == "function" then
				nsh.destroy = function(self, ...)
					if R.active and self.session == R.vsession then
						if self.network_router and self.network_router.unregister then
							pcall(self.network_router.unregister, self.network_router, self)
						end
						self.session = nil
						EntityAux.set_network_session(nil)
						return
					end
					return orig_nsh_destroy(self, ...)
				end
			end
		end

		-- 6. NetworkRouter：拦截所有发往房主/远端的出站 RPC
		local nr = rawget(_G, "NetworkRouter")
		if raw_type(nr) == "table" then
			local tx_names = {
				"transmit_to_all", "transmit_to_all_others", "transmit_to_all_others_except",
				"transmit_to", "transmit_to_specified",
			}
			for i = 1, #tx_names do
				local mname = tx_names[i]
				local orig = nr[mname]
				if raw_type(orig) == "function" then
					nr[mname] = function(self, ...)
						if R.active then
							return
						end
						return orig(self, ...)
					end
				end
			end
		end

		-- 7. Unit.level 与 Unit.flow_event 垫片（支撑关卡残骸克隆恢复 & 退路模式）
		local u_tbl = rawget(_G, "Unit")
		if raw_type(u_tbl) == "table" then
			local orig_level = u_tbl.level
			if raw_type(orig_level) == "function" then
				u_tbl.level = function(unit)
					if R.active and unit then
						local ov = R.unit_level_override[unit]
						if ov ~= nil then
							return ov
						end
					end
					return orig_level(unit)
				end
			end

			local orig_flow = u_tbl.flow_event
			if raw_type(orig_flow) == "function" then
				u_tbl.flow_event = function(unit, event_name)
					if R.active and unit and (event_name == "on_dead" or event_name == "set_dead") then
						local lid = R.level_unit_to_id[unit]
						if lid then
							if CFG.WRECK_RECOVERY_MODE == "keep_intact" then
								-- 退路模式：不触发单向残骸流事件，保持模型完好但任务 HUD 照常成功/失败
								return
							end
							R.wrecked_level_ids[lid] = true
						end
					end
					return orig_flow(unit, event_name)
				end
			end
		end
	end

	-- -------------------------------------------------------------------------
	-- 延迟挂钩游戏层类（NetworkRoom / StateMissionStart / StateGame / StateTransition / Camera / Hotjoin / MissionManager / Hud / Trophy）
	-- -------------------------------------------------------------------------
	local function hook_lobby_class(cls, key)
		if raw_type(cls) ~= "table" or R.hooked[key] then return end
		R.hooked[key] = true

		local function wrap_ret(mname, fn)
			local orig = cls[mname]
			if raw_type(orig) == "function" then
				cls[mname] = function(self, ...)
					if R.lobby_fake then
						return fn(self, ...)
					end
					return orig(self, ...)
				end
			end
		end

		wrap_ret("is_host", function() return false end)
		wrap_ret("is_valid", function() return true end)
		wrap_ret("has_lobby", function() return true end)
		wrap_ret("state", function() return "joined" end)
		wrap_ret("lobby_host", function() return (R.player and R.player.virtual_host_peer) or "__replay_host__" end)
		wrap_ret("host", function() return (R.player and R.player.virtual_host_peer) or "__replay_host__" end)
		wrap_ret("game_session_host", function() return (R.player and R.player.virtual_host_peer) or "__replay_host__" end)
		wrap_ret("members", function()
			local out = {}
			if R.player and R.player.peer_list then
				for i = 1, #R.player.peer_list do
					out[i] = R.player.peer_list[i]
				end
			end
			local mp = (Network and Network.peer_id and Network.peer_id()) or "__local_spectator__"
			out[#out + 1] = mp
			return out
		end)
		wrap_ret("num_members", function()
			return (R.player and R.player.peer_list and (#R.player.peer_list + 1)) or 2
		end)

		local noops = {
			"update", "set_data", "set_filter_value", "update_room_values",
			"make_game_session_host", "clear_game_session_host", "leave", "destroy",
		}
		for i = 1, #noops do
			wrap_ret(noops[i], function() return end)
		end
	end

	local function hook_game_classes()
		hook_lobby_class(rawget(_G, "NetworkRoom"), "NetworkRoom")
		hook_lobby_class(rawget(_G, "NetworkLobby"), "NetworkLobby")

		-- StateTransition：若目标状态为 menu 且处于退出回放阶段，提前解除假大厅让 StateMenu 恢复单人房主
		local st = rawget(_G, "StateTransition")
		if raw_type(st) == "table" and not R.hooked.StateTransition then
			R.hooked.StateTransition = true
			local orig_enter = st.on_enter
			if raw_type(orig_enter) == "function" then
				st.on_enter = function(self, params, ...)
					if R.exiting and raw_type(params) == "table" and params.wanted_state == "menu" then
						cleanup_replay_state(false)
					end
					return orig_enter(self, params, ...)
				end
			end
		end

		-- StateMissionStart：禁止写存档，资源加载完后自动放行进入 StateGame
		local sms = rawget(_G, "StateMissionStart")
		if raw_type(sms) == "table" and not R.hooked.StateMissionStart then
			R.hooked.StateMissionStart = true
			local orig_save = sms.do_save
			if raw_type(orig_save) == "function" then
				sms.do_save = function(self, ...)
					if R.active then return end
					return orig_save(self, ...)
				end
			end
			local orig_upd = sms.update
			if raw_type(orig_upd) == "function" then
				sms.update = function(self, dt, ...)
					if R.active then
						local ready = true
						if self.generated_level and self.generated_level.has_loaded_resources then
							local ok_g, gres = pcall(self.generated_level.has_loaded_resources, self.generated_level)
							if ok_g and not gres then ready = false end
						end
						if Boot and Boot.package_manager and Boot.package_manager.is_package_online then
							local ok_p, pres = pcall(Boot.package_manager.is_package_online, Boot.package_manager, "resource_packages/mission_common")
							if ok_p and not pres then ready = false end
						end
						if ready then
							self.has_received_mission_start_signal = true
							if raw_type(self.start_timer) == "number" and self.start_timer > CFG.MISSION_START_MAX_WAIT then
								self.start_timer = CFG.MISSION_START_MAX_WAIT
							end
						end
					end
					return orig_upd(self, dt, ...)
				end
			end
		end

		-- StateGame：生命周期、首帧淡入、关卡实体登记、输入/暂停/倍速/退出保护
		local sg = rawget(_G, "StateGame")
		if raw_type(sg) == "table" and not R.hooked.StateGame then
			R.hooked.StateGame = true

			local orig_enter = sg.on_enter
			if raw_type(orig_enter) == "function" then
				sg.on_enter = function(self, params, ...)
					local r1, r2 = orig_enter(self, params, ...)
					if R.active then
						local ok, err = pcall(function()
							R.state_game = self
							R.router = self.network_router
							R.spawner = self.entity_spawner
							R.in_game = true
							R.has_faded_in = false
							R.fade_in_timer = 0
							R.real_dt = 0
							R.post_seek_nudge_frames = 0
							R.initial_pump_done = false
							capture_level_units(self.entity_spawner)
							log_msg("已进入回放 StateGame，等待首帧同步并开始喂数据", "INFO")
						end)
						if not ok then abort_replay(err) end
					end
					return r1, r2
				end
			end

			local orig_exit = sg.on_exit
			if raw_type(orig_exit) == "function" then
				sg.on_exit = function(self, ...)
					local was_replay = R.active and (R.state_game == self)
					local r1, r2 = orig_exit(self, ...)
					if was_replay then
						cleanup_replay_state(R.exiting)
					end
					return r1, r2
				end
			end

			local orig_added = sg.on_added_to_session
			if raw_type(orig_added) == "function" then
				sg.on_added_to_session = function(self, ...)
					if R.active then
						-- 0 本地玩家：不发 rpc_add_local_player_request，直接进入 ingame 观战态
						self.game_state = "ingame"
						return
					end
					return orig_added(self, ...)
				end
			end

			local orig_pre = sg.pre_update
			if raw_type(orig_pre) == "function" then
				sg.pre_update = function(self, dt, ...)
					if R.active and R.in_game and R.state_game == self then
						R.real_dt = raw_type(dt) == "number" and dt or 0
						local ok_i, err_i = pcall(function()
							handle_replay_keyboard()
							local now = os.clock()
							if now - R.last_cmd_poll >= CFG.CMD_POLL_INTERVAL then
								R.last_cmd_poll = now
								poll_command_file()
							end
						end)
						if not ok_i then abort_replay(err_i) end

						-- 暂停时组件模拟 dt=0 定格画面（Seek 后保留 2 帧微步进刷新新实体），倍速时同步缩放组件模拟 dt
						local sim_dt = dt
						if R.player then
							if R.player.paused then
								if R.post_seek_nudge_frames > 0 then
									R.post_seek_nudge_frames = R.post_seek_nudge_frames - 1
									sim_dt = 0.001 -- 【暂定】暂停态 Seek 后的微步进 dt
								else
									sim_dt = 0
								end
							else
								sim_dt = dt * R.player.speed
							end
						end
						return orig_pre(self, sim_dt, ...)
					end
					return orig_pre(self, dt, ...)
				end
			end

			local orig_upd = sg.update
			if raw_type(orig_upd) == "function" then
				sg.update = function(self, dt, ...)
					if R.active and R.in_game and R.state_game == self then
						-- 0 本地玩家不会触发原版 on_entity_spawned 淡入，这里主动淡入防黑屏
						if not R.has_faded_in then
							R.fade_in_timer = R.fade_in_timer + (raw_type(dt) == "number" and dt or 0)
							local x, y = get_preferred_camera_pos(R.player and R.player.last_camera_pos)
							if x or R.fade_in_timer >= 0.25 then
								R.has_faded_in = true
								self.has_faded_in = true
								snap_camera_now(R.player and R.player.last_camera_pos)
								if self.fade_manager then
									self.fade_manager:fade_in(CFG.FADE_IN_DURATION)
								end
								log_msg("观战首帧淡入已触发", "INFO")
							end
						end
						-- 防止任何原版逻辑把 wants_exit 置真踢去结算页
						self.wants_exit = false
						local ok_rel, err_rel = pcall(replay_release_waiting_objectives)
						if not ok_rel and not R.logged_objective_release_err then
							R.logged_objective_release_err = true
							log_msg("补发任务物件同步信号出错: " .. tostring(err_rel), "WARN")
						end
						local sim_dt = dt
						if R.player then
							if R.player.paused then
								sim_dt = 0
							else
								sim_dt = dt * R.player.speed
							end
						end
						return orig_upd(self, sim_dt, ...)
					end
					return orig_upd(self, dt, ...)
				end
			end

			-- 拦截原版局内输入，避免按键触发本地热加入
			local orig_input = sg.handle_input
			if raw_type(orig_input) == "function" then
				sg.handle_input = function(self, ...)
					if R.active then return end
					return orig_input(self, ...)
				end
			end

			-- 拦截关卡实体删除 RPC：改走藏不删
			local orig_del_lvl = sg.rpc_sync_deleted_level_entity
			if raw_type(orig_del_lvl) == "function" then
				sg.rpc_sync_deleted_level_entity = function(self, sender, lid)
					if R.active then
						if raw_type(lid) == "number" then
							hide_level_unit_by_id(lid)
						end
						return
					end
					return orig_del_lvl(self, sender, lid)
				end
			end

			-- 拦截遥测、存档、赞踩、断线踢出和任务结算退出
			local block_sg = {
				"send_mission_end_telemetry", "send_leave_telemetry", "rpc_on_standing_change",
				"rpc_on_mission_done", "on_lobby_connection_lost", "on_network_fatal_error",
				"on_network_host_error", "on_removed_from_session",
			}
			for i = 1, #block_sg do
				local mname = block_sg[i]
				local orig = sg[mname]
				if raw_type(orig) == "function" then
					sg[mname] = function(self, ...)
						if R.active then return end
						return orig(self, ...)
					end
				end
			end
		end

		-- HotjoinManager：回放中禁止显示"按 X 加入"提示
		local hjm = rawget(_G, "HotjoinManager")
		if raw_type(hjm) == "table" and not R.hooked.HotjoinManager then
			R.hooked.HotjoinManager = true
			local orig_can = hjm.can_pad_join
			if raw_type(orig_can) == "function" then
				hjm.can_pad_join = function(self, ...)
					if R.active then return false end
					return orig_can(self, ...)
				end
			end
		end

		-- MissionManager：Seek 瞬间静默完成横幅，避免一口气弹出多个任务完成动画与音效
		local mm = rawget(_G, "MissionManager")
		if raw_type(mm) == "table" and not R.hooked.MissionManager then
			R.hooked.MissionManager = true
			local orig_show = mm.show_objective_completed
			if raw_type(orig_show) == "function" then
				mm.show_objective_completed = function(self, ...)
					if R.active and R.player and R.player.is_seeking then
						return
					end
					return orig_show(self, ...)
				end
			end
		end

		-- CameraManager：默认走原版跟随全部目标，切换为 P1..P4 时临时过滤 targets
		local cm = rawget(_G, "CameraManager")
		if raw_type(cm) == "table" and not R.hooked.CameraManager then
			R.hooked.CameraManager = true
			local orig_cam_upd = cm.update
			if raw_type(orig_cam_upd) == "function" then
				cm.update = function(self, dt, ...)
					-- 2026-11-27 用户要：暂停时只停时间，镜头照常跟随（拖进度条后镜头跟过去）
					if R.active and R.in_game and R.player and R.player.paused and raw_type(R.real_dt) == "number" and R.real_dt > 0 then
						dt = R.real_dt
					end
					if R.active and R.in_game and R.cam_mode >= 1 and R.cam_mode <= 4 and raw_type(self.targets) == "table" then
						local av = find_player_avatar_by_slot(R.cam_mode)
						if av and Unit.alive(av) then
							local saved = self.targets
							-- 原版 targets 的值是 {look_ahead, bias} 表，不能填 true
							self.targets = { [av] = saved[av] or { look_ahead = 0, bias = 1 } }
							local ok, r1, r2 = pcall(orig_cam_upd, self, dt, ...)
							self.targets = saved
							if ok then return r1, r2 end
						end
					end
					return orig_cam_upd(self, dt, ...)
				end
			end
		end

		-- Hud：绘制屏幕角落回放状态栏
		local hud = rawget(_G, "Hud")
		if raw_type(hud) == "table" and not R.hooked.Hud then
			R.hooked.Hud = true
			local orig_hud = hud.pre_update_and_draw_hud
			if raw_type(orig_hud) == "function" then
				hud.pre_update_and_draw_hud = function(self, ...)
					local r1, r2 = orig_hud(self, ...)
					if R.active and R.in_game then
						draw_replay_hud(self)
					end
					return r1, r2
				end
			end
		end

		-- TrophyManager：回放期间禁成就触发
		local tm = rawget(_G, "TrophyManager")
		if raw_type(tm) == "table" and not R.hooked.TrophyManager then
			R.hooked.TrophyManager = true
			local orig_tm_upd = tm.update
			if raw_type(orig_tm_upd) == "function" then
				tm.update = function(self, ...)
					if R.active then return end
					return orig_tm_upd(self, ...)
				end
			end
			local orig_tm_kill = tm.on_killed
			if raw_type(orig_tm_kill) == "function" then
				tm.on_killed = function(self, ...)
					if R.active then return end
					return orig_tm_kill(self, ...)
				end
			end
		end
	end

	-- 兜底：游戏退出时干净关文件
	local sd = rawget(_G, "shutdown")
	if raw_type(sd) == "function" and not R.hooked.shutdown then
		R.hooked.shutdown = true
		rawset(_G, "shutdown", function(...)
			if R.active then
				cleanup_replay_state(false)
			end
			return sd(...)
		end)
	end

	pcall(hook_foundation)
	pcall(hook_game_classes)

	-- WorldManager.update：延迟补挂游戏类钩子 + 飞船大厅低频轮询 netplay.txt
	local wm = rawget(_G, "WorldManager")
	if raw_type(wm) == "table" and raw_type(wm.update) == "function" and not R.hooked.wm then
		R.hooked.wm = true
		local orig_wm = wm.update
		wm.update = function(self, ...)
			if not R.hooked.all_done then
				pcall(hook_game_classes)
				if R.hooked.StateGame and R.hooked.StateMissionStart and R.hooked.StateTransition
					and R.hooked.NetworkRoom and R.hooked.CameraManager and R.hooked.Hud
					and R.hooked.HotjoinManager and R.hooked.MissionManager then
					R.hooked.all_done = true
				end
			end
			if not R.active and not R.exiting then
				local sm = Boot and Boot.state_machine
				if sm and sm.get_current_state_name and sm:get_current_state_name() == "menu" then
					local now = os.clock()
					if now - R.last_trigger_poll >= CFG.TRIGGER_POLL_INTERVAL then
						R.last_trigger_poll = now
						local ok, err = pcall(function()
							local target_path = read_trigger_file()
							if not target_path then
								-- 用户移除了 netplay.txt，清除已消费记录以便下次放置重新触发
								R.consumed_trigger_path = nil
							elseif target_path ~= R.consumed_trigger_path then
								try_start_replay_from_menu(target_path)
							end
						end)
						if not ok then
							log_msg("探测 netplay.txt 异常: " .. tostring(err), "ERROR")
						end
					end
				end
			end
			return orig_wm(self, ...)
		end
	end
end
