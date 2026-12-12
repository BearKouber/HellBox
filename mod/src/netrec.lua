-- [netrec] HD1 联机数据录制器（原版回放第 1 步，任务 C）。
-- 由 build.py 追加到 lua/character_states/character_state_machine 末尾，排在 src/hb_log.lua 后面。
-- 仅用于自用/开发（已列在 build.py 的 PRIVATE_SCRIPTS 中，不进公开发行包）。
--
-- 开关与输出路径：
--   进关卡（StateGame.on_enter）时检查 %APPDATA%/Arrowhead/Helldivers/hellbox/netrec-on.txt 是否存在；
--   不存在则本局完全不录，所有已包函数仅做一次本地布尔判断即直通原函数（零开销）。
--   存在则录到 %APPDATA%/Arrowhead/Helldivers/hellbox/netrec/<YYYYMMDD_HHMMSS>_<mission_seed>.nrec，
--   离开关卡（StateGame.on_exit）时写文件尾统计、关键帧索引、全量字典与 NEND 尾标记并关闭文件。
--
-- 文件格式规范见 delivery/format.md（.nrec v1，小端序）。
-- 所有录制逻辑均由 pcall 包裹，出错立即安全止损关闭本局录制并用 HellBoxLog 记录，绝不影响游戏正常运行。
do
	local G = rawget(_G, "HellBoxNetRecState") or {}
	rawset(_G, "HellBoxNetRecState", G)

	-- =========================================================================
	-- 常量（全部标注【源码】或【暂定】）
	-- =========================================================================
	local CFG = {
		FORMAT_VERSION = 1,            --【暂定】.nrec 文件格式版本号
		SAMPLE_INTERVAL = 0.03,        --【源码】lua__network__network_global.lua:57 Network.set_max_transmit_rate(0.03)（约 33.3Hz）
		SAMPLE_INTERVAL_MS = 30,       --【源码】同上，0.03 秒 = 30 毫秒
		KEYFRAME_INTERVAL = 10.0,      --【暂定】关键帧周期（秒），供回放端拖进度条用
		KEYFRAME_INTERVAL_MS = 10000,  --【暂定】同上，10000 毫秒
		HB_STATE_INTERVAL = 0.25,      --【暂定】HellBox 修正参数与状态栏快照节流采样周期（秒，仅变化或关键帧落盘）
		FLUSH_BYTES = 32768,           --【暂定】写盘缓冲刷新阈值（32 KB）
		INLINE_STR_MIN_LEN = 128,      --【暂定】超过此字节数的一次性字符串不入字典，走 INLINE_STR
		INVALID_GO_ID = 65535,         --【源码】foundation__lua__util__network_util.lua:1 INVALID_GAME_OBJECT_ID = 65535
		CLIENT_G_FIX_REV = 1,          --【暂定】任务 G 客机录制补全版本标记（不改 .nrec v1 格式）
	}

	-- 记录类型编号（与 delivery/format.md 严格一致）
	local REC = {
		DICT_ADD = 1,
		FRAME = 2,
		GO_CREATE = 3,
		GO_UPDATE = 4,
		GO_DESTROY = 5,
		GO_MIGRATE = 6,
		RPC = 7,
		KEYFRAME = 8,
		PLAYER_META = 9,
		HB_STATE = 10,
		FOOTER = 255,
	}

	-- 值类型标记（与 delivery/format.md 严格一致）
	local VT = {
		NIL = 0,
		FALSE = 1,
		TRUE = 2,
		INT = 3,
		UINT32 = 4,
		F32 = 5,
		F64 = 6,
		STR = 7,
		VEC3 = 8,
		QUAT = 9,
		VEC2 = 10,
		ARRAY = 11,
		INLINE_STR = 12,
		GOID = 13,
	}

	-- RPC 目标模式
	local TMODE = {
		ALL = 0,
		OTHERS = 1,
		OTHERS_EXCEPT = 2,
		TO = 3,
		SPECIFIED = 4,
		RECEIVED = 5,
	}

	-- GameObject 分类
	local GOKIND = {
		PRE_DEFINED = 0,
		DYNAMIC = 1,
		LEVEL = 2,
		PARENTED = 3,
	}

	-- 高频连续模拟量字段名：在非采样帧跳过，按 SAMPLE_INTERVAL（0.03s）采样；
	-- 其余离散字段（bool / unit / int / 装备 / 血量 / 开火开关等）每次写入即时做 delta 比较，0 帧延迟不漏记。
	local CONTINUOUS_FIELDS = {
		position_x = true,
		position_y = true,
		position_z = true,
		position = true,
		rotation = true,
		rotation_angle = true,
		turret_rotation = true,
		attack_direction = true,
		downed_aim = true,
		grenade_charge = true,
		look_ahead = true,
		heat = true,
		rounds_normalized = true,
		charge = true,
		percent_done = true,
	}

	-- 纯连续组件（其所有同步字段都是连续模拟量）：在非采样帧可整块 O(1) 跳过 write_fields
	-- （arcweapon 不列入：需即时捕获 heat 0 <-> >0 过零跳变驱动蓄力音效，玩家级数量极少）
	local CONTINUOUS_ONLY_COMPS = {
		mover = true,
		navmesh_mover = true,
		pattern_shooter_attachment = true,
	}

	-- 开火/动作瞬态 RPC：录制前立即冲刷该单位（及持枪者）挂起的连续位姿字段，消除 30ms 节流造成的开火朝向/动作错拍
	local POSE_ALIGN_RPCS = {
		rpc_firearm_fire_single = true,
		rpc_turret_fire_single = true,
		rpc_launcher_turret_fire_single = true,
		rpc_enemy_shoot_single = true,
		rpc_enemy_shoot_event = true,
		rpc_pattern_shoot_event = true,
		rpc_animation_event = true,
	}

	-- mission_state 字符串与网络整数映射【源码】lua__settings__network_type_conversions.lua:106-130
	local MISSION_STATE_TO_INT = {
		pending = 0,
		complete = 1,
		failed = 2,
	}

	-- =========================================================================
	-- 本地缓存常用标准库与引擎函数（LuaJIT jit.off() 解释器下减少查表开销）
	-- =========================================================================
	local raw_type = rawget(_G, "ORIGINAL_TYPE") or type --【源码】foundation__lua__base__patches.lua:104-105
	local floor = math.floor
	local frexp = math.frexp
	local ldexp = math.ldexp
	local huge = math.huge
	local char = string.char
	local byte = string.byte
	local concat = table.concat
	local tsort = table.sort
	local pairs = pairs
	local ipairs = ipairs
	local next = next
	local pcall = pcall
	local select = select
	local tostring = tostring
	local unpack = unpack

	local BYTE = {}
	for i = 0, 255 do
		BYTE[i] = char(i)
	end

	-- 只量录制代码自己的耗时。Application.time_since_launch() 一帧内不变（2026-11-27 实录 8636 帧耗时全是 0），
	-- 改用 os.clock()（游戏 message_manager 也用它；Windows 下精度约 1 毫秒，多帧平均仍可信）
	local os_clock = os.clock
	local function now_sec()
		return os_clock()
	end

	local function log_msg(msg, level)
		local fn = rawget(_G, "HellBoxLog")
		if fn then
			fn("netrec", tostring(msg), level or "INFO")
		end
	end

	local function hellbox_dir()
		local appdata = os.getenv("APPDATA")
		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function is_netrec_enabled()
		local d = hellbox_dir()
		if not d then
			return false
		end
		-- 2026-11-30：关闭 HellBox 后停止录像功能
		-- 2026-12-04（批次 0d）：对局中关掉 / 闪退时这一局别的照开着打完，但自动录像要 HellBox 程序在跑，看心跳本身（live_off）
		local alive = rawget(_G, "HellBoxAlive")
		local alive_off = raw_type(alive) == "table" and (raw_type(alive.live_off) == "function" and alive.live_off
			or (raw_type(alive.off) == "function" and alive.off)) or nil
		if alive_off and alive_off() then
			return false
		end
		-- 2026-11-27：HellBox 默认开录制后，回放局本身不能再录一遍
		local np = rawget(_G, "HellBoxNetPlayState")
		if raw_type(np) == "table" and rawget(np, "active") then
			return false
		end
		-- HellBox 战绩页的开关：netrec-off.txt 在就不录（两个都在以 off 为准）
		local off = io.open(d .. "netrec-off.txt", "rb")
		if off then
			off:close()
			return false
		end
		local f = io.open(d .. "netrec-on.txt", "rb")
		if not f then
			return false
		end
		f:close()
		return true
	end

	-- 静默创建输出目录（通过 FFI 调 kernel32.CreateDirectoryA，不弹黑窗）
	local ffi_mkdir_ready = false
	local kernel32_lib = nil

	local function ensure_dir(path)
		if not ffi_mkdir_ready then
			ffi_mkdir_ready = true
			-- 只用已经加载好的 ffi，不调游戏改过的 require 去找（找不到时可能引擎断言，pcall 拦不住）；
			-- 拿不到就不建目录，目录由 Claude 安装时预先建好（2026-11-27 审查改）
			local pkg = rawget(_G, "package")
			local loaded = pkg and rawget(pkg, "loaded")
			local ffi = loaded and rawget(loaded, "ffi")
			local ok_ffi = ffi ~= nil
			if ok_ffi and ffi then
				pcall(ffi.cdef, "int __stdcall CreateDirectoryA(const char* lpPathName, void* lpSecurityAttributes);")
				local ok_k, k32 = pcall(ffi.load, "kernel32")
				if ok_k and k32 then
					kernel32_lib = k32
				end
			end
		end
		if kernel32_lib then
			pcall(kernel32_lib.CreateDirectoryA, path, nil)
		end
	end

	-- =========================================================================
	-- 纯 Lua 二进制编码器（小端序，兼容 LuaJIT 2.0.3 + jit.off()）
	-- =========================================================================
	local ENC = {}

	function ENC.u8(v)
		v = floor(v or 0)
		if v < 0 then v = 0 elseif v > 255 then v = 255 end
		return BYTE[v]
	end

	function ENC.u16(v)
		v = floor(v or 0)
		if v < 0 then v = 0 elseif v > 65535 then v = 65535 end
		local b1 = v % 256
		return BYTE[b1] .. BYTE[(v - b1) / 256]
	end

	function ENC.u32(v)
		v = floor(v or 0)
		if v < 0 then v = 0 elseif v > 4294967295 then v = 4294967295 end
		local b1 = v % 256; v = (v - b1) / 256
		local b2 = v % 256; v = (v - b2) / 256
		local b3 = v % 256; v = (v - b3) / 256
		return BYTE[b1] .. BYTE[b2] .. BYTE[b3] .. BYTE[v % 256]
	end

	function ENC.u64(v)
		v = floor(v or 0)
		if v < 0 then v = 0 end
		local lo = v % 4294967296
		local hi = floor((v - lo) / 4294967296)
		return ENC.u32(lo) .. ENC.u32(hi)
	end

	function ENC.uvarint(v)
		v = floor(v or 0)
		if v < 0 then v = 0 end
		if v < 128 then
			return BYTE[v]
		end
		local out = {}
		local n = 0
		while v >= 128 do
			local b = v % 128
			n = n + 1
			out[n] = BYTE[b + 128]
			v = (v - b) / 128
		end
		n = n + 1
		out[n] = BYTE[v]
		return concat(out, "", 1, n)
	end

	function ENC.svarint(v)
		v = floor(v or 0)
		local zz = v >= 0 and (v * 2) or ((-v) * 2 - 1)
		return ENC.uvarint(zz)
	end

	function ENC.f32(x)
		if x == 0 then
			return "\0\0\0\0"
		end
		local sign = 0
		if x < 0 then
			sign = 128
			x = -x
		end
		if x ~= x then
			return "\0\0\192\127"
		end
		if x == huge then
			return BYTE[0] .. BYTE[0] .. BYTE[128] .. BYTE[sign + 127]
		end
		local m, e = frexp(x)
		local exp = e + 126
		if exp <= 0 then
			local mant = floor(ldexp(m, e + 149) + 0.5)
			local b1 = mant % 256; mant = (mant - b1) / 256
			local b2 = mant % 256; local b3 = (mant - b2) / 256
			return BYTE[b1] .. BYTE[b2] .. BYTE[b3] .. BYTE[sign]
		elseif exp >= 255 then
			return BYTE[0] .. BYTE[0] .. BYTE[128] .. BYTE[sign + 127]
		else
			local mant = floor((m * 2 - 1) * 8388608 + 0.5)
			if mant >= 8388608 then
				mant = 0
				exp = exp + 1
			end
			if exp >= 255 then
				return BYTE[0] .. BYTE[0] .. BYTE[128] .. BYTE[sign + 127]
			end
			local b1 = mant % 256; mant = (mant - b1) / 256
			local b2 = mant % 256; local b3 = (mant - b2) / 256
			local e_lo = exp % 2
			return BYTE[b1] .. BYTE[b2] .. BYTE[b3 + e_lo * 128] .. BYTE[sign + (exp - e_lo) / 2]
		end
	end

	function ENC.f64(x)
		if x == 0 then
			return "\0\0\0\0\0\0\0\0"
		end
		local sign = 0
		if x < 0 then
			sign = 128
			x = -x
		end
		if x ~= x then
			return "\0\0\0\0\0\0\248\127"
		end
		if x == huge then
			return "\0\0\0\0\0\0\240" .. BYTE[sign + 127]
		end
		local m, e = frexp(x)
		local exp = e + 1022
		local mant
		if exp <= 0 then
			mant = floor(ldexp(m, e + 1074) + 0.5)
			exp = 0
		elseif exp >= 2047 then
			return "\0\0\0\0\0\0\240" .. BYTE[sign + 127]
		else
			mant = floor((m * 2 - 1) * 4503599627370496 + 0.5)
			if mant >= 4503599627370496 then
				mant = 0
				exp = exp + 1
			end
			if exp >= 2047 then
				return "\0\0\0\0\0\0\240" .. BYTE[sign + 127]
			end
		end
		local b1 = mant % 256; mant = (mant - b1) / 256
		local b2 = mant % 256; mant = (mant - b2) / 256
		local b3 = mant % 256; mant = (mant - b3) / 256
		local b4 = mant % 256; mant = (mant - b4) / 256
		local b5 = mant % 256; mant = (mant - b5) / 256
		local b6 = mant % 256; mant = (mant - b6) / 256
		local b7 = mant % 16
		local e_lo = exp % 16
		local e_hi = (exp - e_lo) / 16
		return BYTE[b1] .. BYTE[b2] .. BYTE[b3] .. BYTE[b4]
			.. BYTE[b5] .. BYTE[b6] .. BYTE[b7 + e_lo * 16] .. BYTE[sign + e_hi]
	end

	function ENC.raw_str(s)
		s = tostring(s or "")
		return ENC.uvarint(#s) .. s
	end

	-- =========================================================================
	-- Schema 元数据（按需延迟加载一次，供 GOID 标记与远端对象字段查询）
	-- =========================================================================
	local SCHEMA = {
		loaded = false,
		field_goid_kind = {},     -- field_name -> 1 (single go_id) | 2 (array of go_id)
		field_conv_kind = {},     -- field_name -> "unit"|"ua4"|"ua8"|"ua3"|"ga4"|"ga8"|"pos"|"rot"|"ca24"|"ca51"|"mstate"|"color"|"rot_or_ang"
		rpc_arg_goid_kind = {},   -- rpc_name -> { [arg_idx] = 1|2 }
		pre_defined_fields = {},  -- obj_type -> { fname1, fname2, ... }
		go_fields_lookup = nil,   -- lua/generated/game_object_fields_lookup
		go_fields_arrays = {},    -- go_type -> { [batch_idx] = fname }
	}

	local function load_schema()
		if SCHEMA.loaded then
			return
		end
		SCHEMA.loaded = true

		local ok_nos, nos = pcall(require, "lua/settings/network_object_settings")
		if ok_nos and raw_type(nos) == "table" then
			local function scan_fields(flist)
				for _, f in ipairs(flist) do
					local fname = f.name
					local ft = f.type
					if ft == "unit" then
						SCHEMA.field_goid_kind[fname] = 1
						SCHEMA.field_conv_kind[fname] = "unit"
					elseif ft == "unit_array_4" then
						SCHEMA.field_goid_kind[fname] = 2
						SCHEMA.field_conv_kind[fname] = "ua4"
					elseif ft == "unit_array_8" then
						SCHEMA.field_goid_kind[fname] = 2
						SCHEMA.field_conv_kind[fname] = "ua8"
					elseif ft == "unit_array_healbeam" then
						SCHEMA.field_goid_kind[fname] = 2
						SCHEMA.field_conv_kind[fname] = "ua3"
					elseif ft == "goid_array_4" then
						SCHEMA.field_goid_kind[fname] = 2
						SCHEMA.field_conv_kind[fname] = "ga4"
					elseif ft == "goid_array_8" then
						SCHEMA.field_goid_kind[fname] = 2
						SCHEMA.field_conv_kind[fname] = "ga8"
					elseif ft == "position" then
						SCHEMA.field_conv_kind[fname] = "pos"
					elseif ft == "rotation" then
						if SCHEMA.field_conv_kind[fname] == "rot_ang" then
							SCHEMA.field_conv_kind[fname] = "rot_or_ang"
						else
							SCHEMA.field_conv_kind[fname] = "rot"
						end
					elseif ft == "rotation_angle" then
						if SCHEMA.field_conv_kind[fname] == "rot" then
							SCHEMA.field_conv_kind[fname] = "rot_or_ang"
						else
							SCHEMA.field_conv_kind[fname] = "rot_ang"
						end
					elseif ft == "char_array" then
						SCHEMA.field_conv_kind[fname] = "ca24"
					elseif ft == "extended_char_array" then
						SCHEMA.field_conv_kind[fname] = "ca51"
					elseif ft == "mission_state" then
						SCHEMA.field_conv_kind[fname] = "mstate"
					elseif ft == "color" then
						SCHEMA.field_conv_kind[fname] = "color"
					end
				end
			end

			if nos.component_objects then
				for _, flist in pairs(nos.component_objects) do
					if raw_type(flist) == "table" then
						scan_fields(flist)
					end
				end
			end
			if nos.pre_defined_objects then
				for obj_type, flist in pairs(nos.pre_defined_objects) do
					if raw_type(flist) == "table" then
						scan_fields(flist)
						local names = {}
						for i, f in ipairs(flist) do
							names[i] = f.name
						end
						SCHEMA.pre_defined_fields[obj_type] = names
					end
				end
			end
		end

		-- 显式标记这两个整型字段也是 go_id 引用【源码】lua__settings__network_object_settings.lua:1278 & foundation__lua__entity__entity_spawner.lua:172
		SCHEMA.field_goid_kind["parent_go_id"] = 1
		SCHEMA.field_goid_kind["stratagem_unit_goid"] = 1

		local ok_nm, nm = pcall(require, "lua/generated/network_messages")
		if ok_nm and raw_type(nm) == "table" then
			for rpc_name, arg_types in pairs(nm) do
				local m = nil
				for idx, at in ipairs(arg_types) do
					if at == "unit" or at == "game_object_id" then
						m = m or {}
						m[idx] = 1
					elseif at == "unit_array_4" or at == "unit_array_8" then
						m = m or {}
						m[idx] = 2
					end
				end
				if m then
					SCHEMA.rpc_arg_goid_kind[rpc_name] = m
				end
			end
		end

		local ok_fl, fl = pcall(require, "lua/generated/game_object_fields_lookup")
		if ok_fl and raw_type(fl) == "table" then
			SCHEMA.go_fields_lookup = fl
			for go_type, fmap in pairs(fl) do
				local arr = {}
				for fname, bidx in pairs(fmap) do
					arr[bidx] = fname
				end
				SCHEMA.go_fields_arrays[go_type] = arr
			end
		end
	end

	-- =========================================================================
	-- 当前录制会话状态（每局独立，离开关卡清空）
	-- =========================================================================
	local active = false
	local S = nil

	local function buf_push(chunk)
		local n = S.buf_n + 1
		S.buf_n = n
		S.buf[n] = chunk
		local len = #chunk
		S.buf_bytes = S.buf_bytes + len
		S.file_bytes = S.file_bytes + len
	end

	local function flush_buffer()
		if not S or not S.file or S.buf_n == 0 then
			return
		end
		local data = concat(S.buf, "", 1, S.buf_n)
		for i = 1, S.buf_n do
			S.buf[i] = nil
		end
		S.buf_n = 0
		S.buf_bytes = 0
		S.file:write(data)
		S.flushes = S.flushes + 1
	end

	local function emit_record(rec_type, payload)
		local off = S.file_bytes
		buf_push(BYTE[rec_type] .. ENC.uvarint(#payload) .. payload)
		S.counts[rec_type] = (S.counts[rec_type] or 0) + 1
		return off
	end

	-- 获取/分配字符串字典 ID（首次出现时自动先输出 REC_DICT_ADD）
	local function intern_str(str)
		if str == nil or str == "" then
			return 0
		end
		str = tostring(str)
		local id = S.dict_map[str]
		if id then
			return id
		end
		id = S.dict_n + 1
		S.dict_n = id
		S.dict_map[str] = id
		S.dict_list[id] = str
		emit_record(REC.DICT_ADD, ENC.uvarint(id) .. ENC.raw_str(str))
		return id
	end

	-- 确保本帧的 REC_FRAME 已写出（懒写入，安静帧不占空间）
	local function ensure_frame_anchor()
		if S.frame_emitted then
			return
		end
		S.frame_emitted = true
		emit_record(REC.FRAME, ENC.uvarint(S.t_ms) .. ENC.uvarint(S.frame) .. ENC.uvarint(S.dt_ms))
	end

	-- 将字符串转为字节数组，或字节数组转为字符串（用于 player_mission 的 name/platform）
	local function bytes_to_str(v)
		if raw_type(v) == "string" then
			return v
		end
		if raw_type(v) ~= "table" then
			return ""
		end
		local n = #v
		if n == 0 then
			return ""
		end
		local t = {}
		for i = 1, n do
			local b = floor(v[i] or 0)
			if b >= 0 and b <= 255 then
				t[i] = BYTE[b]
			else
				t[i] = ""
			end
		end
		return concat(t, "", 1, n)
	end

	-- =========================================================================
	-- 影子值（Shadow Value）拷贝、比较与编码
	-- 绝不在跨帧表中保留 Bitsquid 临时池 Vector3 / Quaternion userdata 或 TempTableFactory 表！
	-- =========================================================================
	local function clone_wire_val(v)
		local tv = raw_type(v)
		if tv == "number" or tv == "boolean" or tv == "string" or tv == "nil" then
			return v
		elseif tv == "userdata" then
			local tn = Script and Script.type_name and Script.type_name(v)
			if tn == "Vector3" then
				local x, y, z = Vector3.to_elements(v)
				return { _nt = "v3", x = x, y = y, z = z }
			elseif tn == "Quaternion" then
				local x, y, z, w = Quaternion.to_elements(v)
				return { _nt = "q", x = x, y = y, z = z, w = w }
			elseif tn == "Vector2" then
				local x, y = Vector3.to_elements(v)
				return { _nt = "v2", x = x, y = y }
			elseif tn == "Unit" then
				local ea = rawget(_G, "EntityAux")
				return ea and ea.go_id and ea.go_id(v) or CFG.INVALID_GO_ID
			else
				return tostring(v)
			end
		elseif tv == "table" then
			if v._nt then
				if v._nt == "v3" then
					return { _nt = "v3", x = v.x, y = v.y, z = v.z }
				elseif v._nt == "q" then
					return { _nt = "q", x = v.x, y = v.y, z = v.z, w = v.w }
				elseif v._nt == "v2" then
					return { _nt = "v2", x = v.x, y = v.y }
				end
			end
			local out = {}
			for i = 1, #v do
				out[i] = clone_wire_val(v[i])
			end
			return out
		end
		return nil
	end

	local function wire_val_equal(a, b)
		if a == b then
			return true
		end
		local ta = raw_type(a)
		local tb = raw_type(b)
		if ta ~= tb then
			return false
		end
		if ta == "number" then
			-- 两个都是 NaN 视为相等，避免每帧重复写
			return (a ~= a) and (b ~= b)
		end
		if ta ~= "table" then
			return false
		end
		if a._nt or b._nt then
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
			return false
		end
		local na = #a
		if na ~= #b then
			return false
		end
		for i = 1, na do
			if not wire_val_equal(a[i], b[i]) then
				return false
			end
		end
		return true
	end

	-- 将影子值 / 网络原值编码为字节流片段，压入 parts 数组
	local function encode_value_into(parts, n, v, goid_kind)
		local tv = raw_type(v)
		if tv == "nil" then
			n = n + 1; parts[n] = BYTE[VT.NIL]
			return n
		elseif tv == "boolean" then
			n = n + 1; parts[n] = BYTE[v and VT.TRUE or VT.FALSE]
			return n
		elseif tv == "number" then
			if goid_kind == 1 then
				local gid = floor(v)
				if gid < 0 then gid = CFG.INVALID_GO_ID end
				n = n + 1; parts[n] = BYTE[VT.GOID] .. ENC.uvarint(gid)
				return n
			end
			if v == v and v ~= huge and v ~= -huge and floor(v) == v then
				if v >= -2147483648 and v <= 2147483647 then
					n = n + 1; parts[n] = BYTE[VT.INT] .. ENC.svarint(v)
				elseif v > 2147483647 and v <= 4294967295 then
					n = n + 1; parts[n] = BYTE[VT.UINT32] .. ENC.uvarint(v)
				else
					n = n + 1; parts[n] = BYTE[VT.F64] .. ENC.f64(v)
				end
			else
				n = n + 1; parts[n] = BYTE[VT.F32] .. ENC.f32(v)
			end
			return n
		elseif tv == "string" then
			if #v >= CFG.INLINE_STR_MIN_LEN then
				n = n + 1; parts[n] = BYTE[VT.INLINE_STR] .. ENC.raw_str(v)
			else
				local sid = intern_str(v)
				n = n + 1; parts[n] = BYTE[VT.STR] .. ENC.uvarint(sid)
			end
			return n
		elseif tv == "userdata" then
			local tn = Script and Script.type_name and Script.type_name(v)
			if tn == "Vector3" then
				local x, y, z = Vector3.to_elements(v)
				n = n + 1; parts[n] = BYTE[VT.VEC3] .. ENC.f32(x) .. ENC.f32(y) .. ENC.f32(z)
				return n
			elseif tn == "Quaternion" then
				local x, y, z, w = Quaternion.to_elements(v)
				n = n + 1; parts[n] = BYTE[VT.QUAT] .. ENC.f32(x) .. ENC.f32(y) .. ENC.f32(z) .. ENC.f32(w)
				return n
			elseif tn == "Vector2" then
				local x, y = Vector3.to_elements(v)
				n = n + 1; parts[n] = BYTE[VT.VEC2] .. ENC.f32(x) .. ENC.f32(y)
				return n
			elseif tn == "Unit" then
				local ea = rawget(_G, "EntityAux")
				local gid = ea and ea.go_id and ea.go_id(v) or CFG.INVALID_GO_ID
				n = n + 1; parts[n] = BYTE[VT.GOID] .. ENC.uvarint(gid)
				return n
			else
				local sv = tostring(v)
				n = n + 1; parts[n] = BYTE[VT.INLINE_STR] .. ENC.raw_str(sv)
				return n
			end
		elseif tv == "table" then
			local nt = v._nt
			if nt == "v3" then
				n = n + 1; parts[n] = BYTE[VT.VEC3] .. ENC.f32(v.x) .. ENC.f32(v.y) .. ENC.f32(v.z)
				return n
			elseif nt == "q" then
				n = n + 1; parts[n] = BYTE[VT.QUAT] .. ENC.f32(v.x) .. ENC.f32(v.y) .. ENC.f32(v.z) .. ENC.f32(v.w)
				return n
			elseif nt == "v2" then
				n = n + 1; parts[n] = BYTE[VT.VEC2] .. ENC.f32(v.x) .. ENC.f32(v.y)
				return n
			end
			local len = #v
			n = n + 1; parts[n] = BYTE[VT.ARRAY] .. ENC.uvarint(len)
			local elem_gk = (goid_kind == 2) and 1 or nil
			for i = 1, len do
				n = encode_value_into(parts, n, v[i], elem_gk)
			end
			return n
		end
		n = n + 1; parts[n] = BYTE[VT.NIL]
		return n
	end

	-- 提前把字段表里所有涉及到的字典字符串注册进字典，避免在拼装一条记录 payload 时中途插 REC_DICT_ADD 破坏顺序
	local function pre_intern_value(v, goid_kind)
		local tv = raw_type(v)
		if tv == "string" then
			if #v < CFG.INLINE_STR_MIN_LEN then
				intern_str(v)
			end
		elseif tv == "table" and not v._nt then
			local elem_gk = (goid_kind == 2) and 1 or nil
			for i = 1, #v do
				pre_intern_value(v[i], elem_gk)
			end
		end
	end

	-- 从组件 master_state 的原始值直接转成影子网络原值（不调 TempTableFactory / Vector3Aux.unbox，零引擎临时池分配）
	local function state_val_to_wire_shadow(fname, raw_v, conv_ctx)
		local ck = SCHEMA.field_conv_kind[fname]
		if not ck then
			return clone_wire_val(raw_v)
		end
		if ck == "unit" then
			if raw_v == nil then
				return CFG.INVALID_GO_ID
			end
			if raw_type(raw_v) == "number" then
				return raw_v
			end
			local es = conv_ctx and conv_ctx.entity_storage
			return es and es:go_id(raw_v) or CFG.INVALID_GO_ID
		elseif ck == "ua4" or ck == "ua8" or ck == "ua3" then
			local cnt = (ck == "ua4" and 4) or (ck == "ua8" and 8) or 3
			local es = conv_ctx and conv_ctx.entity_storage
			local out = {}
			if raw_type(raw_v) == "table" then
				for i = 1, cnt do
					local u = raw_v[i]
					if u == nil then
						out[i] = CFG.INVALID_GO_ID
					elseif raw_type(u) == "number" then
						out[i] = u
					else
						out[i] = es and es:go_id(u) or CFG.INVALID_GO_ID
					end
				end
			else
				for i = 1, cnt do
					out[i] = CFG.INVALID_GO_ID
				end
			end
			return out
		elseif ck == "ga4" or ck == "ga8" then
			local cnt = (ck == "ga4") and 4 or 8
			local out = {}
			if raw_type(raw_v) == "table" then
				for i = 1, cnt do
					out[i] = raw_v[i] or CFG.INVALID_GO_ID
				end
			else
				for i = 1, cnt do
					out[i] = CFG.INVALID_GO_ID
				end
			end
			return out
		elseif ck == "pos" then
			local tv = raw_type(raw_v)
			if tv == "table" then
				return { _nt = "v3", x = raw_v.x or 0, y = raw_v.y or 0, z = raw_v.z or 0 }
			elseif tv == "userdata" then
				local x, y, z = Vector3.to_elements(raw_v)
				return { _nt = "v3", x = x, y = y, z = z }
			end
			return { _nt = "v3", x = 0, y = 0, z = 0 }
		elseif ck == "rot" or ck == "rot_or_ang" then
			local tv = raw_type(raw_v)
			if tv == "number" then
				return raw_v
			elseif tv == "table" then
				return { _nt = "q", x = raw_v.x or 0, y = raw_v.y or 0, z = raw_v.z or 0, w = raw_v.w or 1 }
			elseif tv == "userdata" then
				local x, y, z, w = Quaternion.to_elements(raw_v)
				return { _nt = "q", x = x, y = y, z = z, w = w }
			end
			return 0
		elseif ck == "ca24" or ck == "ca51" then
			local max_len = (ck == "ca24") and 24 or 51
			local tv = raw_type(raw_v)
			if tv == "string" then
				local out = {}
				local lim = #raw_v
				if lim > max_len then lim = max_len end
				for i = 1, lim do
					out[i] = byte(raw_v, i, i)
				end
				return out
			elseif tv == "table" then
				local out = {}
				for i = 1, #raw_v do
					out[i] = raw_v[i]
				end
				return out
			end
			return {}
		elseif ck == "mstate" then
			if raw_type(raw_v) == "number" then
				return raw_v
			end
			return MISSION_STATE_TO_INT[raw_v] or 0
		elseif ck == "color" then
			if raw_type(raw_v) == "table" then
				if raw_v.x ~= nil then
					return { raw_v.x or 255, raw_v.y or 255, raw_v.z or 255, raw_v.w or 255 }
				else
					return { raw_v[1] or 255, raw_v[2] or 255, raw_v[3] or 255, raw_v[4] or 255 }
				end
			end
			return { 255, 255, 255, 255 }
		else
			return clone_wire_val(raw_v)
		end
	end

	-- =========================================================================
	-- 玩家花名册追踪（供 REC_PLAYER_META 与文件尾完整 roster）
	-- =========================================================================
	local function record_player_meta(go_id, owner_peer, fields, is_owned)
		local slot = floor(fields.index or 0)
		local xp = floor(fields.xp or 0)
		local rnd = fields.using_random_loadout and true or false
		local name_s = bytes_to_str(fields.name)
		local plat_s = bytes_to_str(fields.platform)
		local pflags = (rnd and 1 or 0) + (is_owned and 2 or 0)

		local key = tostring(slot) .. "|" .. tostring(owner_peer or "") .. "|" .. name_s
		local entry = {
			slot_index = slot,
			flags = pflags,
			xp = xp,
			owner_peer = tostring(owner_peer or ""),
			name = name_s,
			platform = plat_s,
		}
		S.roster[key] = entry
		-- 以实际创建过的 player_mission 为准记录确认花名册，避免热加入时的槽位 1 占位条目残留在文件尾
		if S.confirmed_roster then
			S.confirmed_roster[go_id] = entry
		end

		ensure_frame_anchor()
		local owner_sid = intern_str(owner_peer)
		local name_sid = intern_str(name_s)
		local plat_sid = intern_str(plat_s)
		local payload = ENC.uvarint(go_id)
			.. ENC.u8(slot)
			.. ENC.u8(pflags)
			.. ENC.u32(xp)
			.. ENC.uvarint(owner_sid)
			.. ENC.uvarint(name_sid)
			.. ENC.uvarint(plat_sid)
		emit_record(REC.PLAYER_META, payload)
	end

	-- =========================================================================
	-- 核心事件写入函数（GO_CREATE / GO_UPDATE / GO_DESTROY / GO_MIGRATE / RPC）
	-- =========================================================================
	local function emit_go_create(go_id, kind, go_type, owner_peer, wire_fields, is_remote)
		if go_id == nil or go_id == CFG.INVALID_GO_ID then
			return
		end
		if S.alive_objs[go_id] then
			return -- 防止重复创建
		end

		local cloned = {}
		local fnames = {}
		local fn = 0
		if raw_type(wire_fields) == "table" then
			for k, v in pairs(wire_fields) do
				if raw_type(k) == "string" then
					local cv = clone_wire_val(v)
					cloned[k] = cv
					fn = fn + 1
					fnames[fn] = k
				end
			end
		end
		tsort(fnames)

		S.alive_objs[go_id] = {
			go_id = go_id,
			kind = kind,
			go_type = go_type,
			owner_peer = tostring(owner_peer or ""),
			fields = cloned,
		}
		if is_remote and kind == GOKIND.PRE_DEFINED then
			S.remote_data_gos[go_id] = true
		end

		ensure_frame_anchor()
		local type_sid = intern_str(go_type)
		local owner_sid = intern_str(owner_peer)
		for i = 1, fn do
			local fname = fnames[i]
			intern_str(fname)
			pre_intern_value(cloned[fname], SCHEMA.field_goid_kind[fname])
		end

		local parts = {}
		local pn = 1
		parts[1] = ENC.uvarint(go_id)
			.. ENC.u8(kind)
			.. ENC.uvarint(type_sid)
			.. ENC.uvarint(owner_sid)
			.. ENC.uvarint(fn)
		for i = 1, fn do
			local fname = fnames[i]
			local fsid = S.dict_map[fname]
			pn = pn + 1
			parts[pn] = ENC.uvarint(fsid)
			pn = encode_value_into(parts, pn, cloned[fname], SCHEMA.field_goid_kind[fname])
		end
		emit_record(REC.GO_CREATE, concat(parts, "", 1, pn))

		if go_type == "player_mission" then
			record_player_meta(go_id, owner_peer, cloned, not is_remote)
		end
	end

	local function emit_go_update_list(go_id, source, changed_names, changed_vals, count)
		if count <= 0 then
			return
		end
		ensure_frame_anchor()
		for i = 1, count do
			local fname = changed_names[i]
			intern_str(fname)
			pre_intern_value(changed_vals[i], SCHEMA.field_goid_kind[fname])
		end

		local parts = {}
		local pn = 1
		parts[1] = ENC.uvarint(go_id) .. ENC.u8(source) .. ENC.uvarint(count)
		for i = 1, count do
			local fname = changed_names[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(S.dict_map[fname])
			pn = encode_value_into(parts, pn, changed_vals[i], SCHEMA.field_goid_kind[fname])
		end
		emit_record(REC.GO_UPDATE, concat(parts, "", 1, pn))
	end

	local function emit_go_destroy(go_id, destroyer_peer)
		if go_id == nil or go_id == CFG.INVALID_GO_ID then
			return
		end
		if not S.alive_objs[go_id] then
			return
		end
		S.alive_objs[go_id] = nil
		S.remote_data_gos[go_id] = nil

		ensure_frame_anchor()
		local peer_sid = intern_str(destroyer_peer)
		emit_record(REC.GO_DESTROY, ENC.uvarint(go_id) .. ENC.uvarint(peer_sid))
	end

	local function emit_go_migrate(go_id, new_owner_peer, old_owner_peer)
		if go_id == nil or go_id == CFG.INVALID_GO_ID then
			return
		end
		local obj = S.alive_objs[go_id]
		if not obj then
			return
		end
		local new_s = tostring(new_owner_peer or "")
		local old_s = old_owner_peer and tostring(old_owner_peer) or obj.owner_peer
		if obj.owner_peer == new_s then
			return
		end
		obj.owner_peer = new_s
		if obj.kind == GOKIND.PRE_DEFINED then
			if new_s == S.my_peer_id then
				S.remote_data_gos[go_id] = nil
			else
				S.remote_data_gos[go_id] = true
			end
		end

		ensure_frame_anchor()
		local new_sid = intern_str(new_s)
		local old_sid = intern_str(old_s)
		emit_record(REC.GO_MIGRATE, ENC.uvarint(go_id) .. ENC.uvarint(new_sid) .. ENC.uvarint(old_sid))
	end

	local function emit_rpc_now(direction, target_mode, sender_peer, rpc_name, target_peers, args_list, n_args)
		ensure_frame_anchor()
		local sender_sid = intern_str(sender_peer)
		local rpc_sid = intern_str(rpc_name)
		local tcnt = target_peers and #target_peers or 0
		local tsids = {}
		for i = 1, tcnt do
			tsids[i] = intern_str(target_peers[i])
		end
		local arg_gk = SCHEMA.rpc_arg_goid_kind[rpc_name]
		for i = 1, n_args do
			pre_intern_value(args_list[i], arg_gk and arg_gk[i])
		end

		local parts = {}
		local pn = 1
		parts[1] = ENC.u8(direction)
			.. ENC.u8(target_mode)
			.. ENC.uvarint(sender_sid)
			.. ENC.uvarint(rpc_sid)
			.. ENC.uvarint(tcnt)
		for i = 1, tcnt do
			pn = pn + 1
			parts[pn] = ENC.uvarint(tsids[i])
		end
		pn = pn + 1
		parts[pn] = ENC.uvarint(n_args)
		for i = 1, n_args do
			pn = encode_value_into(parts, pn, args_list[i], arg_gk and arg_gk[i])
		end
		emit_record(REC.RPC, concat(parts, "", 1, pn))
	end

	local function record_rpc(direction, target_mode, sender_peer, rpc_name, target_peers, raw_args, n_args)
		if S.in_remote_create > 0 then
			-- 正在远端 mirror_entity 中（原函数先执行，GO_CREATE 将在 orig 返回后立即写出），
			-- 暂存此期间同步发出的 RPC（如 rpc_request_stratagem_info），确保流中严格先有 GO_CREATE 再有 RPC。
			local cloned_args = {}
			for i = 1, n_args do
				cloned_args[i] = clone_wire_val(raw_args[i])
			end
			local tcopy = nil
			if target_peers then
				tcopy = {}
				for i = 1, #target_peers do
					tcopy[i] = tostring(target_peers[i])
				end
			end
			S.deferred_rpcs[#S.deferred_rpcs + 1] = {
				direction, target_mode, tostring(sender_peer or ""), rpc_name, tcopy, cloned_args, n_args
			}
			return
		end
		emit_rpc_now(direction, target_mode, sender_peer, rpc_name, target_peers, raw_args, n_args)
	end

	local function flush_deferred_rpcs()
		if #S.deferred_rpcs == 0 then
			return
		end
		local list = S.deferred_rpcs
		S.deferred_rpcs = {}
		for i = 1, #list do
			local r = list[i]
			emit_rpc_now(r[1], r[2], r[3], r[4], r[5], r[6], r[7])
		end
	end

	-- =========================================================================
	-- 远端对象类型反查与首帧/增量同步辅助
	-- =========================================================================
	local function build_type_index_lookup(spawner)
		local lookup = {}
		if spawner and spawner.network_object_info_lookup then
			for idx, info in pairs(spawner.network_object_info_lookup) do
				local kind = GOKIND.DYNAMIC
				if info.entity_type == "level" then
					kind = GOKIND.LEVEL
				elseif info.entity_type == "parented" then
					kind = GOKIND.PARENTED
				end
				lookup[idx] = {
					go_type = info.object_type,
					kind = kind,
					fields = SCHEMA.go_fields_arrays[info.object_type],
				}
			end
		end
		-- 补全 6 种 pre_defined_objects（player_mission / threat_info 等）
		local net = rawget(_G, "Network")
		if net and net.object_info then
			for obj_type, flist in pairs(SCHEMA.pre_defined_fields) do
				local ok_oi, oi = pcall(net.object_info, obj_type)
				if ok_oi and oi and oi.index then
					lookup[oi.index] = {
						go_type = obj_type,
						kind = GOKIND.PRE_DEFINED,
						fields = flist,
					}
				end
			end
		end
		S.type_index_lookup = lookup
	end

	local function read_remote_object_fields(session, go_id, info)
		local wire_fields = {}
		if not session or not info then
			return wire_fields
		end
		local flist = info.fields
		if flist then
			local gof = GameSession.game_object_field
			for _, fname in pairs(flist) do
				local ok_f, val = pcall(gof, session, go_id, fname)
				if ok_f then
					wire_fields[fname] = val
				end
			end
		end
		return wire_fields
	end

	-- 轮询远端纯数据对象（player_mission / threat_info）的字段变化（仅多人局有条目）
	local function poll_remote_data_objects()
		if not next(S.remote_data_gos) or not S.session then
			return
		end
		local session = S.session
		local gof = GameSession.game_object_field
		local exists_fn = GameSession.game_object_exists
		local cnames, cvals = S.tmp_names, S.tmp_vals
		for go_id in pairs(S.remote_data_gos) do
			local obj = S.alive_objs[go_id]
			if obj and exists_fn(session, go_id) then
				local flist = SCHEMA.pre_defined_fields[obj.go_type]
				if flist then
					local cn = 0
					local shadow = obj.fields
					local meta_changed = false
					for i = 1, #flist do
						local fname = flist[i]
						local ok_f, raw_v = pcall(gof, session, go_id, fname)
						if ok_f then
							local cv = clone_wire_val(raw_v)
							if not wire_val_equal(shadow[fname], cv) then
								shadow[fname] = cv
								cn = cn + 1
								cnames[cn] = fname
								cvals[cn] = cv
								if obj.go_type == "player_mission" and (fname == "name" or fname == "xp" or fname == "using_random_loadout" or fname == "platform" or fname == "index") then
									meta_changed = true
								end
							end
						end
					end
					if cn > 0 then
						emit_go_update_list(go_id, 1, cnames, cvals, cn)
						if meta_changed then
							record_player_meta(go_id, obj.owner_peer, shadow, false)
						end
					end
				end
			end
		end
	end

	-- =========================================================================
	-- 关键帧采集与写出（每 KEYFRAME_INTERVAL 秒一次，供回放端拖进度条重建全场）
	-- =========================================================================
	local function get_anim_state_safe(unit)
		return { Unit.animation_get_state(unit) }
	end

	local function write_keyframe()
		ensure_frame_anchor()

		local kf_idx = S.kf_count
		S.kf_count = kf_idx + 1

		-- 1) 排序全部存活对象 go_id
		local go_ids = {}
		local n_objs = 0
		for gid in pairs(S.alive_objs) do
			n_objs = n_objs + 1
			go_ids[n_objs] = gid
		end
		tsort(go_ids)

		-- 预注册对象部分用到的所有字典字符串
		local obj_field_orders = {}
		for i = 1, n_objs do
			local obj = S.alive_objs[go_ids[i]]
			intern_str(obj.go_type)
			intern_str(obj.owner_peer)
			local fnames = {}
			local fn = 0
			for fname, fval in pairs(obj.fields) do
				fn = fn + 1
				fnames[fn] = fname
				intern_str(fname)
				pre_intern_value(fval, SCHEMA.field_goid_kind[fname])
			end
			tsort(fnames)
			obj_field_orders[i] = fnames
		end

		-- 2) 采集中途加入补发状态（对照 StateGame.on_peer_added_to_session / game_object_sync_done / setup_slave）
		local sg = S.state_game
		local em = sg and sg.entity_manager
		local es = sg and sg.entity_storage
		local ea = rawget(_G, "EntityAux")

		-- 2a. 已毁关卡实体【源码】lua__states__state_game.lua:2872-2874, 3461-3469
		-- 客机热加入收到的 rpc_sync_deleted_level_entity 不会写入 sg.destroyed_level_units，需合并 S.synced_destroyed_levels
		local destroyed_levels = {}
		local dl_seen = {}
		if sg and raw_type(sg.destroyed_level_units) == "table" then
			for i = 1, #sg.destroyed_level_units do
				local lid = sg.destroyed_level_units[i]
				if raw_type(lid) == "number" and not dl_seen[lid] then
					dl_seen[lid] = true
					destroyed_levels[#destroyed_levels + 1] = lid
				end
			end
		end
		if S.synced_destroyed_levels then
			for lid in pairs(S.synced_destroyed_levels) do
				if raw_type(lid) == "number" and not dl_seen[lid] then
					dl_seen[lid] = true
					destroyed_levels[#destroyed_levels + 1] = lid
				end
			end
		end

		-- 2b. 已发现隐藏目标【源码】lua__states__state_game.lua:2876 & lua__managers__mission_manager.lua:703-713
		-- 客机热加入收到的 rpc_sync_found_hidden_objectives 不会写入 mm.found_hidden_objectives，需合并 S.synced_found_hidden
		local found_hidden = {}
		local fh_seen = {}
		if sg and sg.mission_manager and sg.mission_manager.get_found_hidden_objectives then
			local ok_h, hlist = pcall(sg.mission_manager.get_found_hidden_objectives, sg.mission_manager)
			if ok_h and raw_type(hlist) == "table" then
				for i = 1, #hlist do
					local hidx = hlist[i]
					if raw_type(hidx) == "number" and not fh_seen[hidx] then
						fh_seen[hidx] = true
						found_hidden[#found_hidden + 1] = hidx
					end
				end
			end
		end
		if S.synced_found_hidden then
			for hidx in pairs(S.synced_found_hidden) do
				if raw_type(hidx) == "number" and not fh_seen[hidx] then
					fh_seen[hidx] = true
					found_hidden[#found_hidden + 1] = hidx
				end
			end
		end

	-- 安全遍历某组件的全部存活实体（含已暂停的），避免组件未注册时抛错
	local function collect_component_units(em, cname)
		local out = {}
		local cmap = em and em.component_name_to_contexts
		local entry = cmap and cmap[cname]
		if raw_type(entry) == "table" and raw_type(entry.slave) == "table" then
			for unit, sctx in pairs(entry.slave) do
				out[unit] = sctx
			end
		end
		local pmap = em and em.paused_contexts
		local pentry = pmap and pmap[cname]
		if raw_type(pentry) == "table" then
			for unit, pctx in pairs(pentry) do
				if not out[unit] and raw_type(pctx) == "table" and pctx.slave_context then
					out[unit] = pctx.slave_context
				end
			end
		end
		return out
	end

	-- 安全读取组件状态（优先读 master state，否则退回 slave state；永不因缺键抛错）
	local function get_comp_state_safe(ea, unit, cname, sctx)
		if ea and raw_type(ea.cache_master_context) == "table" then
			local m = ea.cache_master_context[unit]
			local mc = m and m[cname]
			if raw_type(mc) == "table" and raw_type(mc.state) == "table" then
				return mc.state
			end
		end
		return sctx and sctx.state or nil
	end

	-- 2c. 战备清单/冷却 + 手雷信息【源码】lua__components__inventory_component.lua:85-86, 951-971
		local strat_infos = {}
		local gren_infos = {}
		if em and es then
			local inv_slaves = collect_component_units(em, "inventory")
			for unit, sctx in pairs(inv_slaves) do
				if Unit.alive(unit) then
					local gid = es:go_id(unit)
					if gid and gid ~= CFG.INVALID_GO_ID and S.alive_objs[gid] then
						local st = get_comp_state_safe(ea, unit, "inventory", sctx)
						if raw_type(st) == "table" then
							if raw_type(st.stratagems) == "table" then
								for slot_i, si in ipairs(st.stratagems) do
									if raw_type(si) == "table" and si.id then
										strat_infos[#strat_infos + 1] = {
											gid, slot_i, floor(si.id or 0), floor(si.upgrade_value or 0), si.cooldown_timer or 0
										}
									end
								end
							end
							if raw_type(st.grenade_unit_path) == "string" and st.grenade_unit_path ~= "" then
								intern_str(st.grenade_unit_path)
								gren_infos[#gren_infos + 1] = { gid, st.grenade_unit_path }
							end
						end
					end
				end
			end
		end

		-- 2d. 搬运/交互任务状态【源码】objective_carry_object_component.lua:231,603,699 & objective_interact_object_component.lua:315,836,1189
		-- 客机 slave 收到 rpc_on_mission_state_changed 时写入 forced_mission_state，需一并检查
		local mission_states = {}
		if em and es then
			local obj_comps = { "objective_carry_object", "objective_interact_object" }
			for ci = 1, 2 do
				local cname = obj_comps[ci]
				local slaves = collect_component_units(em, cname)
				for unit, sctx in pairs(slaves) do
					if Unit.alive(unit) then
						local gid = es:go_id(unit)
						if gid and gid ~= CFG.INVALID_GO_ID and S.alive_objs[gid] then
							local st = get_comp_state_safe(ea, unit, cname, sctx)
							if raw_type(st) == "table" then
								local ms_val = st.mission_state
								if (not ms_val or ms_val == "pending" or ms_val == 0)
									and st.forced_mission_state and st.forced_mission_state ~= "pending" and st.forced_mission_state ~= 0 then
									ms_val = st.forced_mission_state
								end
								if ms_val and ms_val ~= "pending" then
									local ms_int = MISSION_STATE_TO_INT[ms_val] or (raw_type(ms_val) == "number" and ms_val or 0)
									if ms_int ~= 0 then
										mission_states[#mission_states + 1] = { gid, ms_int }
									end
								end
							end
						end
					end
				end
			end
		end

		-- 2e. 角色/敌人/护送 NPC 动画状态【源码】character/enemy/npc_escort_component.lua game_object_sync_done
		local anim_states = {}
		if em and es then
			local anim_comps = { "character", "enemy", "npc_escort" }
			for ci = 1, 3 do
				local slaves = collect_component_units(em, anim_comps[ci])
				for unit in pairs(slaves) do
					if Unit.alive(unit) then
						local gid = es:go_id(unit)
						if gid and gid ~= CFG.INVALID_GO_ID and S.alive_objs[gid] then
							local ok_a, astate = pcall(get_anim_state_safe, unit)
							if ok_a and raw_type(astate) == "table" and #astate > 0 then
								pre_intern_value(astate, nil)
								anim_states[#anim_states + 1] = { gid, astate }
							end
						end
					end
				end
			end
		end

		-- 2f. 撤离信标倒计时【源码】extract_beacon_component.lua:138, 391-396
		local extract_cds = {}
		if em and es then
			local slaves = collect_component_units(em, "extract_beacon")
			for unit, sctx in pairs(slaves) do
				if Unit.alive(unit) then
					local gid = es:go_id(unit)
					if gid and gid ~= CFG.INVALID_GO_ID and S.alive_objs[gid] then
						local st = get_comp_state_safe(ea, unit, "extract_beacon", sctx)
						if raw_type(st) == "table" and st.activated and st.extraction_timer and st.extraction_time then
							extract_cds[#extract_cds + 1] = { gid, st.extraction_timer, st.extraction_time }
						end
					end
				end
			end
		end

		-- 2g. 据点坚守波次与自动补给【源码】objective_fortify_object_component.lua:260, 344
		local fortify_states = {}
		if em and es then
			local slaves = collect_component_units(em, "objective_fortify_object")
			for unit, sctx in pairs(slaves) do
				if Unit.alive(unit) then
					local gid = es:go_id(unit)
					if gid and gid ~= CFG.INVALID_GO_ID and S.alive_objs[gid] then
						local st = get_comp_state_safe(ea, unit, "objective_fortify_object", sctx)
						if raw_type(st) == "table" then
							fortify_states[#fortify_states + 1] = {
								gid,
								floor(st.current_wave or 0),
								floor((st.capture_time_left or 0) * 1000 + 0.5),
								st.all_waves_spawned and 1 or 0,
								st.autodrop_time_left or 0,
							}
						end
					end
				end
			end
		end

		-- 2h. 雷达巡逻队 HUD 信息【源码】lua__managers__patrol_manager.lua:841-851, 951-966
		local patrol_hud = {}
		if sg and sg.patrol_manager and raw_type(sg.patrol_manager.patrol_hud_info) == "table" then
			local phi = sg.patrol_manager.patrol_hud_info
			for i = 1, #phi do
				local item = phi[i]
				if raw_type(item) == "table" and raw_type(item.position) == "table" then
					patrol_hud[#patrol_hud + 1] = { item.position.x or 0, item.position.y or 0, floor(item.amount or 1) }
				end
			end
		end

		-- 2i. 额外标量/位置信息（试炼场计时、复活点、镜头位置）
		local extras_flags = 0
		local pg_time = nil
		if sg and sg.time_keeper and sg.time_keeper.get_time_elapsed then
			local ok_t, tv = pcall(sg.time_keeper.get_time_elapsed, sg.time_keeper)
			if ok_t and raw_type(tv) == "number" then
				extras_flags = extras_flags + 1
				pg_time = tv
			end
		end
		local rpx, rpy, rpz
		if sg and raw_type(sg.respawn_position) == "table" then
			extras_flags = extras_flags + 2
			rpx = sg.respawn_position.x or 0
			rpy = sg.respawn_position.y or 0
			rpz = sg.respawn_position.z or 0
		end
		local cmx, cmy, cmz
		local cm = rawget(_G, "CameraManager")
		if cm and cm.get_position then
			local ok_c, cpos = pcall(cm.get_position, cm)
			if ok_c and cpos then
				local ok_e, ex, ey, ez = pcall(Vector3.to_elements, cpos)
				if ok_e and ex then
					extras_flags = extras_flags + 4
					cmx, cmy, cmz = ex, ey, ez
				end
			end
		end

		-- 3) 组装关键帧二进制负载（此时所有字典字符串均已注册）
		local parts = {}
		local pn = 1
		parts[1] = "KFRM"
			.. ENC.uvarint(kf_idx)
			.. ENC.uvarint(S.t_ms)
			.. ENC.uvarint(S.frame)
			.. ENC.uvarint(n_objs)

		for i = 1, n_objs do
			local obj = S.alive_objs[go_ids[i]]
			local fnames = obj_field_orders[i]
			local fn = #fnames
			pn = pn + 1
			parts[pn] = ENC.uvarint(obj.go_id)
				.. ENC.u8(obj.kind)
				.. ENC.uvarint(S.dict_map[obj.go_type] or 0)
				.. ENC.uvarint(S.dict_map[obj.owner_peer] or 0)
				.. ENC.uvarint(fn)
			for j = 1, fn do
				local fname = fnames[j]
				pn = pn + 1
				parts[pn] = ENC.uvarint(S.dict_map[fname] or 0)
				pn = encode_value_into(parts, pn, obj.fields[fname], SCHEMA.field_goid_kind[fname])
			end
		end

		-- Section 2 编码
		pn = pn + 1; parts[pn] = ENC.uvarint(#destroyed_levels)
		for i = 1, #destroyed_levels do
			pn = pn + 1; parts[pn] = ENC.uvarint(destroyed_levels[i])
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#found_hidden)
		for i = 1, #found_hidden do
			pn = pn + 1; parts[pn] = ENC.uvarint(found_hidden[i])
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#strat_infos)
		for i = 1, #strat_infos do
			local e = strat_infos[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(e[1]) .. ENC.u8(e[2]) .. ENC.uvarint(e[3]) .. ENC.u8(e[4]) .. ENC.f32(e[5])
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#gren_infos)
		for i = 1, #gren_infos do
			local e = gren_infos[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(e[1]) .. ENC.uvarint(S.dict_map[e[2]] or 0)
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#mission_states)
		for i = 1, #mission_states do
			local e = mission_states[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(e[1]) .. ENC.u8(e[2])
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#anim_states)
		for i = 1, #anim_states do
			local e = anim_states[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(e[1])
			pn = encode_value_into(parts, pn, e[2], nil)
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#extract_cds)
		for i = 1, #extract_cds do
			local e = extract_cds[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(e[1]) .. ENC.f32(e[2]) .. ENC.f32(e[3])
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#fortify_states)
		for i = 1, #fortify_states do
			local e = fortify_states[i]
			pn = pn + 1
			parts[pn] = ENC.uvarint(e[1]) .. ENC.uvarint(e[2]) .. ENC.uvarint(e[3]) .. ENC.u8(e[4]) .. ENC.f32(e[5])
		end

		pn = pn + 1; parts[pn] = ENC.uvarint(#patrol_hud)
		for i = 1, #patrol_hud do
			local e = patrol_hud[i]
			pn = pn + 1
			parts[pn] = ENC.f32(e[1]) .. ENC.f32(e[2]) .. ENC.uvarint(e[3])
		end

		pn = pn + 1; parts[pn] = ENC.u8(extras_flags)
		if pg_time ~= nil then
			pn = pn + 1; parts[pn] = ENC.f32(pg_time)
		end
		if rpx ~= nil then
			pn = pn + 1; parts[pn] = ENC.f32(rpx) .. ENC.f32(rpy) .. ENC.f32(rpz)
		end
		if cmx ~= nil then
			pn = pn + 1; parts[pn] = ENC.f32(cmx) .. ENC.f32(cmy) .. ENC.f32(cmz)
		end

		local kf_offset = emit_record(REC.KEYFRAME, concat(parts, "", 1, pn))
		S.kf_index[#S.kf_index + 1] = { kf_idx, S.t_ms, S.frame, kf_offset }
		S.last_kf_time = S.sim_time
		flush_buffer()
	end

	-- =========================================================================
	-- 会话启动、结束与错误安全止损
	-- =========================================================================
	local function collect_initial_players(params)
		local out = {}
		local list = params and params.active_players
		local plat = Application and Application.platform and Application.platform() or "win32"
		local my_peer = Network and Network.peer_id and Network.peer_id() or ""
		local um = rawget(_G, "UserManager")
		local sm = rawget(_G, "SaveManager")
		local gs = rawget(_G, "GameSettings")

		if raw_type(list) ~= "table" or #list == 0 then
			local main_pad = gs and gs.get_main_pad_number and gs.get_main_pad_number() or 0
			list = { { player_index = 1, owned = true, pad_number = main_pad, peer_id = my_peer } }
		end

		for i = 1, #list do
			local p = list[i]
			if raw_type(p) == "table" then
				local slot = floor(p.player_index or i)
				local owned = p.owned and true or false
				local name = p.name
				local xp = p.xp
				local rnd = p.using_random_loadout
				local peer = p.peer_id or (owned and my_peer or "")
				if owned and (not name or xp == nil) and um and sm then
					local pad = p.pad_number or (gs and gs.get_main_pad_number and gs.get_main_pad_number() or 0)
					local ok_u, uid = pcall(um.get_user_id, um, pad)
					if not name then
						local ok_n, n = pcall(um.get_name, um, pad)
						if ok_n and n then name = n end
					end
					if xp == nil and ok_u then
						local ok_x, xv = pcall(sm.user_get, sm, "player_xp", uid)
						if ok_x and raw_type(xv) == "number" then xp = xv end
					end
					if rnd == nil and ok_u then
						local ok_r, rv = pcall(sm.user_get, sm, "use_random_loadout", uid)
						if ok_r then rnd = rv and true or false end
					end
				end
				out[#out + 1] = {
					slot_index = slot,
					flags = ((rnd and 1 or 0) + (owned and 2 or 0)),
					xp = floor(xp or 0),
					name = tostring(name or ""),
					peer_id = tostring(peer or ""),
					platform = tostring(p.platform or plat),
				}
			end
		end
		return out
	end

	local function finish_session(reason)
		if not active or not S then
			active = false
			S = nil
			return
		end
		local sess = S
		active = false
		S = nil

		pcall(function()
			if not sess.file then
				return
			end
			-- 补记当前未结算帧耗时
			if sess.frame_cpu_sec > 0 then
				local fms = sess.frame_cpu_sec * 1000
				sess.perf_measured_frames = sess.perf_measured_frames + 1
				sess.perf_total_ms = sess.perf_total_ms + fms
				if fms > sess.perf_max_ms then
					sess.perf_max_ms = fms
				end
				sess.frame_cpu_sec = 0
			end

			local body_bytes = sess.file_bytes
			local avg_ms = sess.perf_measured_frames > 0 and (sess.perf_total_ms / sess.perf_measured_frames) or 0

			-- 组装完整玩家花名册（优先使用实局 player_mission 确认过的花名册，避免热加入初始占位条目撞槽位 1）
			local roster_arr = {}
			if sess.confirmed_roster and next(sess.confirmed_roster) ~= nil then
				local dedup = {}
				for _, r in pairs(sess.confirmed_roster) do
					local dkey = tostring(r.slot_index) .. "|" .. tostring(r.owner_peer or "") .. "|" .. tostring(r.name or "")
					dedup[dkey] = r
				end
				for _, r in pairs(dedup) do
					roster_arr[#roster_arr + 1] = r
				end
			else
				for _, r in pairs(sess.roster) do
					roster_arr[#roster_arr + 1] = r
				end
			end
			tsort(roster_arr, function(a, b)
				if a.slot_index ~= b.slot_index then
					return a.slot_index < b.slot_index
				end
				return a.name < b.name
			end)

			local parts = {}
			local pn = 1
			local c = sess.counts
			parts[1] = ENC.u32(sess.frame)
				.. ENC.u32(sess.t_ms)
				.. ENC.u64(body_bytes)
				.. ENC.u32(c[REC.DICT_ADD] or 0)
				.. ENC.u32(c[REC.FRAME] or 0)
				.. ENC.u32(c[REC.GO_CREATE] or 0)
				.. ENC.u32(c[REC.GO_UPDATE] or 0)
				.. ENC.u32(c[REC.GO_DESTROY] or 0)
				.. ENC.u32(c[REC.GO_MIGRATE] or 0)
				.. ENC.u32(c[REC.RPC] or 0)
				.. ENC.u32(c[REC.KEYFRAME] or 0)
				.. ENC.u32(c[REC.PLAYER_META] or 0)
				.. ENC.u32(sess.perf_measured_frames)
				.. ENC.f64(sess.perf_total_ms)
				.. ENC.f32(avg_ms)
				.. ENC.f32(sess.perf_max_ms)
				.. ENC.u32(sess.flushes + 1)
				.. ENC.raw_str(reason or "on_exit")
				.. ENC.u8(#roster_arr)

			for i = 1, #roster_arr do
				local r = roster_arr[i]
				pn = pn + 1
				parts[pn] = ENC.u8(r.slot_index)
					.. ENC.u8(r.flags)
					.. ENC.u32(r.xp)
					.. ENC.raw_str(r.owner_peer)
					.. ENC.raw_str(r.name)
					.. ENC.raw_str(r.platform)
			end

			pn = pn + 1; parts[pn] = ENC.u32(#sess.kf_index)
			for i = 1, #sess.kf_index do
				local k = sess.kf_index[i]
				pn = pn + 1
				parts[pn] = ENC.u32(k[1]) .. ENC.u32(k[2]) .. ENC.u32(k[3]) .. ENC.u64(k[4])
			end

			pn = pn + 1; parts[pn] = ENC.u32(sess.dict_n)
			for i = 1, sess.dict_n do
				pn = pn + 1
				parts[pn] = ENC.raw_str(sess.dict_list[i])
			end

			local footer_payload = concat(parts, "", 1, pn)
			local footer_offset = sess.file_bytes
			local footer_chunk = BYTE[REC.FOOTER] .. ENC.uvarint(#footer_payload) .. footer_payload
			local trailer = ENC.u64(footer_offset) .. ENC.u16(CFG.FORMAT_VERSION) .. ENC.u16(0) .. "NEND"

			-- 将剩余缓冲 + Footer + Trailer 一次落盘
			if sess.buf_n > 0 then
				sess.file:write(concat(sess.buf, "", 1, sess.buf_n))
			end
			sess.file:write(footer_chunk)
			sess.file:write(trailer)
			sess.file:close()

			local total_size = footer_offset + #footer_chunk + #trailer
			log_msg(string.format(
				"录制结束(%s): %s | %.1fs %d帧 %d字节 | 创建=%d 增量=%d 销毁=%d RPC=%d 关键帧=%d | 平均=%.3fms 最大=%.3fms",
				tostring(reason), tostring(sess.path), sess.t_ms / 1000, sess.frame, total_size,
				c[REC.GO_CREATE] or 0, c[REC.GO_UPDATE] or 0, c[REC.GO_DESTROY] or 0,
				c[REC.RPC] or 0, c[REC.KEYFRAME] or 0, avg_ms, sess.perf_max_ms
			), "INFO")
		end)
	end

	-- =========================================================================
	-- HellBox 修正参数 / 战备平衡 / 状态栏实时快照录制（REC.HB_STATE = 0x0A）
	-- =========================================================================
	local color_cal = nil

	local function calibrate_color_reader()
		if color_cal ~= nil then
			return color_cal
		end
		color_cal = { mode = "fallback" }
		local col_fn = rawget(_G, "Color")
		local q_cls = rawget(_G, "Quaternion")
		if raw_type(col_fn) == "function" and raw_type(q_cls) == "table" and raw_type(q_cls.to_elements) == "function" then
			local ok_c, sample = pcall(col_fn, 251, 13, 67, 199)
			if ok_c and sample ~= nil then
				local ok_e, e1, e2, e3, e4 = pcall(q_cls.to_elements, sample)
				if ok_e and raw_type(e1) == "number" and raw_type(e2) == "number" and raw_type(e3) == "number" and raw_type(e4) == "number" then
					local scale = (e1 <= 1.01 and e2 <= 1.01 and e3 <= 1.01 and e4 <= 1.01) and 255 or 1
					local a1, a4 = floor(e1 * scale + 0.5), floor(e4 * scale + 0.5)
					if a1 >= 249 and a1 <= 253 then
						color_cal = { mode = "q_argb", scale = scale }
					elseif a4 >= 249 and a4 <= 253 then
						color_cal = { mode = "q_rgba", scale = scale }
					else
						color_cal = { mode = "q_argb", scale = scale }
					end
				end
			end
		end
		return color_cal
	end

	local function extract_rgba(col)
		if col == nil then
			return 255, 240, 220, 140
		end
		if raw_type(col) == "table" then
			local a = tonumber(col[1] or col.a) or 255
			local r = tonumber(col[2] or col.r) or 240
			local g = tonumber(col[3] or col.g) or 220
			local b = tonumber(col[4] or col.b) or 140
			return floor(a + 0.5), floor(r + 0.5), floor(g + 0.5), floor(b + 0.5)
		end
		local cal = calibrate_color_reader()
		if cal.mode == "q_argb" or cal.mode == "q_rgba" then
			local q_cls = rawget(_G, "Quaternion")
			local ok_e, e1, e2, e3, e4 = pcall(q_cls.to_elements, col)
			if ok_e and raw_type(e1) == "number" and raw_type(e2) == "number" and raw_type(e3) == "number" and raw_type(e4) == "number" then
				local sc = cal.scale or 1
				if cal.mode == "q_rgba" then
					return floor(e4 * sc + 0.5), floor(e1 * sc + 0.5), floor(e2 * sc + 0.5), floor(e3 * sc + 0.5)
				end
				return floor(e1 * sc + 0.5), floor(e2 * sc + 0.5), floor(e3 * sc + 0.5), floor(e4 * sc + 0.5)
			end
		end
		return 255, 240, 220, 140
	end

	local function emit_hb_state(force)
		if not active or not S then
			return
		end
		local sg = S.state_game
		if raw_type(sg) ~= "table" then
			return
		end
		local bp = rawget(_G, "BetterPerks")
		local bl = rawget(_G, "BetterLoadout")
		local cm = rawget(_G, "CustomModifiersMod")
		local bus = rawget(_G, "HellBoxBus")

		local bal_on = false
		if raw_type(bp) == "table" and raw_type(bp.is_active) == "function" then
			local ok_b, b = pcall(bp.is_active)
			if ok_b and b == true then bal_on = true end
		elseif raw_type(bl) == "table" and raw_type(bl.is_balance_game) == "function" then
			local ok_b, b = pcall(bl.is_balance_game)
			if ok_b and b == true then bal_on = true end
		end

		local cmod_on = false
		if raw_type(cm) == "table" and raw_type(cm.export_replay_ext) == "function" then
			local ok_e, ex = pcall(cm.export_replay_ext)
			if ok_e and raw_type(ex) == "table" then cmod_on = true end
		end

		-- 采集各玩家 better_perks 状态（静默协议/阵地核心/拾荒者等）
		local perks = {}
		if bal_on and raw_type(sg.players) == "table" and raw_type(bp) == "table" and raw_type(bp.export_replay_perk_state) == "function" then
			for _, p in pairs(sg.players) do
				local go = raw_type(p) == "table" and p.player_go or nil
				local ok_e, exists = pcall(function() return go and go:exists() end)
				if ok_e and exists then
					local ok_a, av = pcall(function() return go:has("avatar_unit") and go:get("avatar_unit") end)
					if ok_a and av then
						local ok_ps, ps = pcall(bp.export_replay_perk_state, av, sg)
						if ok_ps and raw_type(ps) == "table" and raw_type(ps.perk) == "string" and ps.perk ~= "" then
							local ok_i, si = pcall(function() return go:has("index") and go:get("index") end)
							local ok_o, po = pcall(function() return go:owner() end)
							perks[#perks + 1] = {
								slot = (ok_i and tonumber(si)) or 0,
								peer_id = (ok_o and po ~= nil) and tostring(po) or "",
								perk = ps.perk,
								pflags = tonumber(ps.pflags) or 0,
								val_a = tonumber(ps.val_a) or 0,
								val_b = tonumber(ps.val_b) or 0,
							}
						end
					end
				end
			end
			tsort(perks, function(a, b)
				if a.slot ~= b.slot then return a.slot < b.slot end
				return a.peer_id < b.peer_id
			end)
		end

		-- 采集 HellBoxBus 全量 200+ 修正参数实时 HUD 状态栏行
		local hud_lines = {}
		if raw_type(bus) == "table" and raw_type(bus._hud_providers) == "table" then
			local ordered = {}
			for id, prov in pairs(bus._hud_providers) do
				if id ~= "netplay_replay_hud" and raw_type(prov) == "table" and raw_type(prov.fn) == "function" then
					ordered[#ordered + 1] = prov
				end
			end
			tsort(ordered, function(a, b)
				local oa, ob = tonumber(a.order) or 500, tonumber(b.order) or 500
				if oa ~= ob then return oa < ob end
				return tostring(a.id) < tostring(b.id)
			end)
			local app = rawget(_G, "Application")
			local now_t = (raw_type(app) == "table" and raw_type(app.time_since_launch) == "function")
				and (select(2, pcall(app.time_since_launch)) or now_sec()) or now_sec()
			for i = 1, #ordered do
				if #hud_lines >= 24 then break end
				local ok_h, res = pcall(ordered[i].fn, sg, now_t)
				if ok_h and raw_type(res) == "table" then
					for j = 1, #res do
						if #hud_lines >= 24 then break end
						local item = res[j]
						if raw_type(item) == "table" and item[1] ~= nil then
							local txt = tostring(item[1])
							if txt ~= "" then
								if #txt > 240 then txt = txt:sub(1, 240) end
								local a, r, g, b = extract_rgba(item[2])
								hud_lines[#hud_lines + 1] = { txt, a, r, g, b }
							end
						end
					end
				end
			end
		end

		-- 采集动态世界视觉态（昼夜/停电/天气）与 VIP/大魔王/玩家体型缩放（向后兼容尾扩展字段）
		local flags = bal_on and 1 or 0
		local tod_s = ""
		local weather_s = ""
		local vip_slot = 0
		local jugg_slot = 0
		local pscales = {}
		local vscales = {}
		if cmod_on and raw_type(cm) == "table" then
			if (tonumber(cm.blackout_rem) or 0) > 0 then
				flags = flags + 2
			end
			if cm.tod_dirty then
				local p_tod = raw_type(cm.param) == "function" and select(2, pcall(cm.param, "tod", "vanilla")) or "vanilla"
				if raw_type(p_tod) == "string" and p_tod ~= "" and p_tod ~= "vanilla" then
					tod_s = p_tod
				elseif cm.tod_used_ghost then
					tod_s = "ghost_town"
				end
			end
			if raw_type(cm.active_weather) == "string" and cm.active_weather ~= "" and cm.active_weather ~= "vanilla" then
				weather_s = cm.active_weather
			end
			local vip_on = raw_type(cm.param_on) == "function" and select(2, pcall(cm.param_on, "vip_mode")) == true
			local jugg_on = raw_type(cm.param_on) == "function" and select(2, pcall(cm.param_on, "juggernaut_mode")) == true
			if vip_on then
				local vs = tonumber(cm.vip_slot_idx)
				if vs and vs >= 1 and vs <= 255 then
					vip_slot = math.floor(vs)
				end
			end
			local scaled_map = raw_type(cm.scaled_units) == "table" and cm.scaled_units or nil
			local players = raw_type(sg) == "table" and raw_type(sg.players) == "table" and sg.players or nil
			if players then
				local U = rawget(_G, "Unit")
				for idx, p in ipairs(players) do
					if idx >= 1 and idx <= 255 and raw_type(p) == "table" and p.player_go then
						local ok_av, av = pcall(function()
							if p.player_go:exists() then
								return p.player_go:get("avatar_unit")
							end
							return nil
						end)
						if ok_av and av then
							if vip_on and vip_slot == 0 and cm.vip_unit ~= nil and av == cm.vip_unit then
								vip_slot = idx
							end
							if jugg_on and jugg_slot == 0 and cm.jugg_unit ~= nil and av == cm.jugg_unit then
								jugg_slot = idx
							end
							local sc = scaled_map and tonumber(scaled_map[av]) or nil
							if sc == nil and raw_type(U) == "table" and raw_type(U.alive) == "function" and raw_type(U.local_scale) == "function" then
								local ok_ls, ls = pcall(function()
									return U.alive(av) and U.local_scale(av, 0) or nil
								end)
								if ok_ls and ls and raw_type(ls.x) == "number" then
									sc = ls.x
								end
							end
							if raw_type(sc) == "number" and sc == sc and math.abs(sc - 1.0) > 0.03 then
								local sc100 = math.floor(sc * 100 + 0.5)
								if sc100 < 40 then sc100 = 40 elseif sc100 > 300 then sc100 = 300 end
								pscales[#pscales + 1] = { slot = idx, sc100 = sc100 }
							end
						end
					end
				end
			end
			-- 录制场上被缩放载具的 (go_id, sc100)，供回放还原载具体型（向后兼容追加在 HB_STATE 尾部）
			local vmap = raw_type(cm.scaled_vehicles) == "table" and cm.scaled_vehicles or nil
			local es = raw_type(sg) == "table" and sg.entity_storage or nil
			if vmap and es and raw_type(es.go_id) == "function" then
				local U = rawget(_G, "Unit")
				local u_alive = raw_type(U) == "table" and raw_type(U.alive) == "function" and U.alive or nil
				for vu, vsc in pairs(vmap) do
					if raw_type(vsc) == "number" and vsc == vsc and math.abs(vsc - 1.0) > 0.03
						and (not u_alive or select(2, pcall(u_alive, vu)) == true) then
						local ok_id, gid = pcall(es.go_id, es, vu)
						if ok_id and raw_type(gid) == "number" and gid > 0 and gid < 65535 then
							local sc100 = math.floor(vsc * 100 + 0.5)
							if sc100 < 40 then sc100 = 40 elseif sc100 > 300 then sc100 = 300 end
							vscales[#vscales + 1] = { gid = gid, sc100 = sc100 }
						end
					end
				end
				if #vscales > 1 then
					table.sort(vscales, function(a, b) return a.gid < b.gid end)
				end
				if #vscales > 32 then
					for i = #vscales, 33, -1 do vscales[i] = nil end
				end
			end
		end

		-- 纯原版空局且无任何状态行时零写入
		if not bal_on and not cmod_on and #perks == 0 and #hud_lines == 0 and tod_s == "" and weather_s == ""
			and vip_slot == 0 and jugg_slot == 0 and #pscales == 0 and #vscales == 0 then
			if S.last_hb_state_payload == nil then
				return
			end
		end

		local parts = {}
		local pn = 1
		parts[1] = ENC.u8(1) .. ENC.u8(flags) .. ENC.raw_str(tod_s) .. ENC.raw_str(weather_s) .. ENC.u8(#perks)
		for i = 1, #perks do
			local pk = perks[i]
			pn = pn + 1
			parts[pn] = ENC.u8(pk.slot)
				.. ENC.raw_str(pk.peer_id)
				.. ENC.raw_str(pk.perk)
				.. ENC.u8(pk.pflags)
				.. ENC.u16(pk.val_a)
				.. ENC.u16(pk.val_b)
		end
		pn = pn + 1
		parts[pn] = ENC.u8(#hud_lines)
		for i = 1, #hud_lines do
			local hl = hud_lines[i]
			pn = pn + 1
			parts[pn] = ENC.raw_str(hl[1]) .. ENC.u8(hl[2]) .. ENC.u8(hl[3]) .. ENC.u8(hl[4]) .. ENC.u8(hl[5])
		end
		if vip_slot > 0 or jugg_slot > 0 or #pscales > 0 or #vscales > 0 then
			pn = pn + 1
			parts[pn] = ENC.u8(vip_slot) .. ENC.u8(jugg_slot) .. ENC.u8(#pscales)
			for i = 1, #pscales do
				local ps = pscales[i]
				pn = pn + 1
				parts[pn] = ENC.u8(ps.slot) .. ENC.u16(ps.sc100)
			end
			if #vscales > 0 then
				pn = pn + 1
				parts[pn] = ENC.u8(#vscales)
				for i = 1, #vscales do
					local vs = vscales[i]
					pn = pn + 1
					parts[pn] = ENC.u16(vs.gid) .. ENC.u16(vs.sc100)
				end
			end
		end

		local payload = concat(parts, "", 1, pn)
		if not force and payload == S.last_hb_state_payload then
			return
		end
		S.last_hb_state_payload = payload
		ensure_frame_anchor()
		emit_record(REC.HB_STATE, payload)
	end

	local function abort_recording(err)
		local msg = "error: " .. tostring(err)
		log_msg("本局录制异常中止：" .. msg, "ERROR")
		finish_session(msg)
	end

	local function start_session(state_game, params)
		if active then
			finish_session("reenter")
		end
		if not is_netrec_enabled() then
			return
		end

		load_schema()

		local root = hellbox_dir()
		if not root then
			return
		end
		local out_dir = root .. "netrec/"
		ensure_dir(root .. "netrec")

		local seed = floor((params and params.mission_seed) or 0)
		local stamp = os.date("%Y%m%d_%H%M%S")
		local fname = stamp .. "_" .. tostring(seed) .. ".nrec"
		local path = out_dir .. fname
		local f, ferr = io.open(path, "wb")
		if not f then
			log_msg("无法创建录像文件 " .. path .. "：" .. tostring(ferr) .. "（请确认目录 hellbox/netrec 存在）", "ERROR")
			return
		end

		local ng = rawget(_G, "NetworkGlobal")
		local lobby = ng and ng.lobby
		local is_server = false
		local host_peer = ""
		if lobby and lobby.is_host then
			local ok_h, h = pcall(lobby.is_host, lobby)
			if ok_h then is_server = h and true or false end
		end
		if lobby and lobby.lobby_host then
			local ok_lh, lh = pcall(lobby.lobby_host, lobby)
			if ok_lh and lh then host_peer = tostring(lh) end
		end
		local my_peer = (Network and Network.peer_id and Network.peer_id()) and tostring(Network.peer_id()) or ""
		if host_peer == "" and is_server then
			host_peer = my_peer
		end

		local is_hb_ghost = false
		local hp = rawget(_G, "HellBoxPlay")
		if raw_type(hp) == "table" and raw_type(hp.will_ghost) == "function" then
			local ok_g, g = pcall(hp.will_ghost, params)
			if ok_g and g then
				is_hb_ghost = true
			end
		end

		local init_players = collect_initial_players(params)
		local hflags = ((params and params.is_training) and 1 or 0)
			+ ((params and params.is_last_mission) and 2 or 0)
			+ (is_server and 4 or 0)
			+ ((params and params.hotjoined_game) and 8 or 0)
			+ (is_hb_ghost and 16 or 0)

		local hparts = {}
		local hn = 1
		hparts[1] = ENC.u32(os.time())
			.. ENC.f64(rawget(_G, "GAME_TIME") or 0)
			.. ENC.u16(CFG.SAMPLE_INTERVAL_MS)
			.. ENC.u32(CFG.KEYFRAME_INTERVAL_MS)
			.. ENC.u32(seed)
			.. ENC.u32(floor((params and params.provinggrounds_seed) or 0))
			.. ENC.u16(floor((params and params.planet_region) or 1))
			.. ENC.u32(floor((params and params.planet_reward) or 0))
			.. ENC.u8(hflags)
			.. ENC.raw_str((params and params.planet_name) or "")
			.. ENC.raw_str((params and params.game_id) or "")
			.. ENC.raw_str(my_peer)
			.. ENC.raw_str(host_peer)
			.. ENC.raw_str(rawget(_G, "BUILD_GAME_REV") or "")
			.. ENC.raw_str(rawget(_G, "BUILD_GAME_HASH") or "")
			.. ENC.raw_str(rawget(_G, "BUILD_ENGINE_HASH") or "")
			.. ENC.raw_str((Application and Application.platform and Application.platform()) or "win32")
			.. ENC.u8(#init_players)

		for i = 1, #init_players do
			local p = init_players[i]
			hn = hn + 1
			hparts[hn] = ENC.u8(p.slot_index)
				.. ENC.u8(p.flags)
				.. ENC.u32(p.xp)
				.. ENC.raw_str(p.name)
				.. ENC.raw_str(p.peer_id)
				.. ENC.raw_str(p.platform)
		end

		-- 2026-12-03 文件头末尾追加「扩展项」：u8 个数 + 每项 raw_str 键 + raw_str 值。
		-- 读的一方（netplay.lua parse_header、HellBox 录像列表）按 body 长度跳到末尾，旧版本读新录像不受影响；
		-- 旧录像没有这一段 = 没有扩展项。
		--   hb_obj：这一关的「选图」自选任务（"名字:个数,..."），会改地图生成；回放要照它生成同一张图。
		--   hb_cmod_*：本局生效的 200+ 修正参数只读快照（含更好的战备平衡），供回放还原视觉与状态栏。
		--   hb_bl_*：出击槽位拆分 / 更好的战备平衡标志及各玩家真实天赋映射（含新天赋）。
		local ext = {}
		local hs = rawget(_G, "HellBoxStart")
		if raw_type(hs) == "table" and raw_type(hs.custom_obj_spec_for) == "function" then
			local ok_o, spec = pcall(hs.custom_obj_spec_for, seed)
			if ok_o and raw_type(spec) == "string" and spec ~= "" then
				ext[#ext + 1] = { "hb_obj", spec }
			end
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if raw_type(cm) == "table" and raw_type(cm.export_replay_ext) == "function" then
			local ok_cm, cm_ext = pcall(cm.export_replay_ext)
			if ok_cm and raw_type(cm_ext) == "table" then
				local cm_keys = { "hb_cmod_mods", "hb_cmod_world", "hb_cmod_mech", "hb_cmod_bind", "hb_cmod_rules", "hb_cmod_cards" }
				for i = 1, #cm_keys do
					local ck = cm_keys[i]
					local cv = cm_ext[ck]
					if raw_type(cv) == "string" and cv ~= "" then
						ext[#ext + 1] = { ck, cv }
					end
				end
			end
		end
		local bl = rawget(_G, "BetterLoadout")
		if raw_type(bl) == "table" then
			if raw_type(bl.is_split_game) == "function" then
				local ok_sp, sp_on = pcall(bl.is_split_game)
				if ok_sp and sp_on == true then
					ext[#ext + 1] = { "hb_bl_split", "1" }
				end
			end
			if raw_type(bl.is_balance_game) == "function" then
				local ok_bl, bl_on = pcall(bl.is_balance_game)
				if ok_bl and bl_on == true then
					ext[#ext + 1] = { "hb_bl_bal", "1" }
				end
			end
			if raw_type(bl.collect_replay_perks) == "function" then
				local ok_pk, pk_str = pcall(bl.collect_replay_perks, state_game)
				if ok_pk and raw_type(pk_str) == "string" and pk_str ~= "" then
					ext[#ext + 1] = { "hb_bl_perks", pk_str }
				end
			end
		end
		hn = hn + 1
		hparts[hn] = ENC.u8(#ext)
		for i = 1, #ext do
			hn = hn + 1
			hparts[hn] = ENC.raw_str(ext[i][1]) .. ENC.raw_str(ext[i][2])
		end

		local header_body = concat(hparts, "", 1, hn)
		local header_full = "NREC" .. ENC.u16(CFG.FORMAT_VERSION) .. ENC.u16(0) .. ENC.u32(#header_body) .. header_body

		S = {
			file = f,
			path = path,
			state_game = state_game,
			session = nil,
			router = nil,
			spawner = nil,
			my_peer_id = my_peer,
			buf = {},
			buf_n = 0,
			buf_bytes = 0,
			file_bytes = 0,
			flushes = 0,
			counts = {},
			dict_map = {},
			dict_list = {},
			dict_n = 0,
			alive_objs = {},
			remote_data_gos = {},
			type_index_lookup = {},
			roster = {},
			confirmed_roster = {},
			synced_destroyed_levels = {},
			synced_found_hidden = {},
			kf_index = {},
			kf_count = 0,
			frame = 0,
			sim_time = 0,
			t_ms = 0,
			dt_ms = 0,
			frame_emitted = false,
			last_sample_time = -1,
			is_sample_frame = true,
			last_kf_time = -1,
			last_hb_state_t = -1,
			last_hb_state_payload = nil,
			want_keyframe = false,
			initial_kf_done = false,
			in_remote_create = 0,
			deferred_rpcs = {},
			deferred_ctxs = {},
			frame_cpu_sec = 0,
			perf_measured_frames = 0,
			perf_total_ms = 0,
			perf_max_ms = 0,
			tmp_names = {},
			tmp_vals = {},
		}

		for i = 1, #init_players do
			local p = init_players[i]
			local key = tostring(p.slot_index) .. "|" .. p.peer_id .. "|" .. p.name
			S.roster[key] = {
				slot_index = p.slot_index,
				flags = p.flags,
				xp = p.xp,
				owner_peer = p.peer_id,
				name = p.name,
				platform = p.platform,
			}
		end

		buf_push(header_full)
		active = true
		log_msg("开始录制：" .. path .. " (seed=" .. tostring(seed) .. ", is_server=" .. tostring(is_server) .. ", hb_ghost=" .. tostring(is_hb_ghost) .. ", hb_obj=" .. tostring(ext[1] and ext[1][2] or "") .. ")", "INFO")
	end

	-- =========================================================================
	-- 包装 NetworkRouter.receiver（多人局收 RPC 与对象生灭/迁移回调）
	-- =========================================================================
	local function wrap_receiver(router)
		local recv = router and router.receiver
		if raw_type(recv) ~= "table" or rawget(recv, "_netrec_wrapped") then
			return
		end
		rawset(recv, "_netrec_wrapped", true)

		-- 1. game_object_created(recv, go_id, creator_peer)
		local orig_created = rawget(recv, "game_object_created")
		if raw_type(orig_created) == "function" then
			recv.game_object_created = function(r, go_id, creator_peer)
				if not active or not S or router ~= S.router then
					return orig_created(r, go_id, creator_peer)
				end
				S.in_remote_create = S.in_remote_create + 1
				local r1, r2 = orig_created(r, go_id, creator_peer)
				S.in_remote_create = S.in_remote_create - 1
				if active and S then
					local t0 = now_sec()
					local ok, err = pcall(G._rec_remote_created, go_id, creator_peer)
					if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
					if not ok then abort_recording(err) end
				end
				return r1, r2
			end
		end

		-- 2. game_object_destroyed(recv, go_id, destroyer_peer)
		local orig_destroyed = rawget(recv, "game_object_destroyed")
		if raw_type(orig_destroyed) == "function" then
			recv.game_object_destroyed = function(r, go_id, destroyer_peer)
				if not active or not S or router ~= S.router then
					return orig_destroyed(r, go_id, destroyer_peer)
				end
				local r1, r2 = orig_destroyed(r, go_id, destroyer_peer)
				if active and S then
					local t0 = now_sec()
					local ok, err = pcall(emit_go_destroy, go_id, destroyer_peer)
					if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
					if not ok then abort_recording(err) end
				end
				return r1, r2
			end
		end

		-- 3. game_object_migrated_to_me(recv, go_id, old_owner_peer)
		local orig_mig_to = rawget(recv, "game_object_migrated_to_me")
		if raw_type(orig_mig_to) == "function" then
			recv.game_object_migrated_to_me = function(r, go_id, old_owner_peer)
				if not active or not S or router ~= S.router then
					return orig_mig_to(r, go_id, old_owner_peer)
				end
				local r1, r2 = orig_mig_to(r, go_id, old_owner_peer)
				if active and S then
					local t0 = now_sec()
					local ok, err = pcall(emit_go_migrate, go_id, S.my_peer_id, old_owner_peer)
					if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
					if not ok then abort_recording(err) end
				end
				return r1, r2
			end
		end

		-- 4. game_object_migrated_away(recv, go_id, new_owner_peer)
		local orig_mig_away = rawget(recv, "game_object_migrated_away")
		if raw_type(orig_mig_away) == "function" then
			recv.game_object_migrated_away = function(r, go_id, new_owner_peer)
				if not active or not S or router ~= S.router then
					return orig_mig_away(r, go_id, new_owner_peer)
				end
				local r1, r2 = orig_mig_away(r, go_id, new_owner_peer)
				if active and S then
					local t0 = now_sec()
					local ok, err = pcall(emit_go_migrate, go_id, new_owner_peer, S.my_peer_id)
					if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
					if not ok then abort_recording(err) end
				end
				return r1, r2
			end
		end

		-- 5. 全部 128 条 RPC 接收闭包（仅记录远端发来的，排除本机回环避免重复）
		local msgs = router.network_messages
		if raw_type(msgs) == "table" then
			for rpc_name in pairs(msgs) do
				local orig_rpc = rawget(recv, rpc_name)
				if raw_type(orig_rpc) == "function" then
					recv[rpc_name] = function(r, sender_peer, ...)
						if not active or not S or router ~= S.router then
							return orig_rpc(r, sender_peer, ...)
						end
						-- 仅在远端发来时捕获原生 wire_args（orig_rpc 内部会经 read_message_params 覆写 message_cache）
						local is_remote = tostring(sender_peer or "") ~= S.my_peer_id
						local n_args = is_remote and select("#", ...) or 0
						local raw_args = nil
						if is_remote and n_args > 0 then
							raw_args = { ... }
						end
						local r1, r2 = orig_rpc(r, sender_peer, ...)
						if is_remote and active and S then
							local t0 = now_sec()
							local ok, err = pcall(G._rec_remote_rpc, sender_peer, rpc_name, raw_args, n_args)
							if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
							if not ok then abort_recording(err) end
						end
						return r1, r2
					end
				end
			end
		end
	end

	G._tmp_peer1 = G._tmp_peer1 or { nil }
	G._empty_args = G._empty_args or {}

	G._rec_remote_created = function(go_id, creator_peer)
		if S.session and not S.alive_objs[go_id] then
			local tidx = GameSession.game_object_type(S.session, go_id)
			local info = S.type_index_lookup[tidx]
			local go_type = info and info.go_type or ("unknown_type_" .. tostring(tidx))
			local kind = info and info.kind or GOKIND.DYNAMIC
			local wfields = read_remote_object_fields(S.session, go_id, info)
			emit_go_create(go_id, kind, go_type, creator_peer, wfields, true)
		end
		if S.in_remote_create == 0 then
			flush_deferred_rpcs()
		end
	end

	G._rec_remote_rpc = function(sender_peer, rpc_name, raw_args, n_args)
		-- 客机热加入收到的已毁关卡 / 已发现隐藏目标补发：缓存供关键帧 Section 2 合并写出
		if rpc_name == "rpc_sync_deleted_level_entity" and raw_args and raw_type(raw_args[1]) == "number" then
			S.synced_destroyed_levels[raw_args[1]] = true
		elseif rpc_name == "rpc_sync_found_hidden_objectives" and raw_args and raw_type(raw_args[1]) == "table" then
			for i = 1, #raw_args[1] do
				local hidx = raw_args[1][i]
				if raw_type(hidx) == "number" then
					S.synced_found_hidden[hidx] = true
				end
			end
		end
		local tp = G._tmp_peer1
		tp[1] = S.my_peer_id
		record_rpc(1, TMODE.RECEIVED, sender_peer, rpc_name, tp, raw_args or G._empty_args, n_args)
		tp[1] = nil
	end

	G._rec_tx_rpc = function(router, mode, msg, targets)
		local cache = router.message_cache[msg]
		local n_args = cache and (cache[0] - 1) or 0
		-- 开火/动作 RPC 落盘前先冲刷对应单位（及持枪者/载具）的连续位姿，保证开火帧 0ms 朝向对齐
		if not S.is_sample_frame and POSE_ALIGN_RPCS[msg] and n_args >= 1 and G._flush_deferred_for_goid then
			local gid1 = cache[1]
			if raw_type(gid1) == "number" then
				local o1 = S.alive_objs[gid1]
				local f1 = o1 and o1.fields
				local gid2 = f1 and (f1.wielder or f1.current_seat_unit) or nil
				if raw_type(gid2) ~= "number" then gid2 = nil end
				G._flush_deferred_for_goid(gid1, gid2)
			end
		end
		record_rpc(0, mode, S.my_peer_id, msg, targets, cache, n_args)
	end

	G._rec_tx_rpc1 = function(router, mode, msg, peer)
		local cache = router.message_cache[msg]
		local n_args = cache and (cache[0] - 1) or 0
		local tp = G._tmp_peer1
		tp[1] = peer
		record_rpc(0, mode, S.my_peer_id, msg, tp, cache, n_args)
		tp[1] = nil
	end

	G._rec_go_create_ent = function(spawner, go_id, go_type, parent_go_id)
		local kind = (parent_go_id ~= nil) and GOKIND.PARENTED or GOKIND.DYNAMIC
		local init_fields = spawner.entity_manager and spawner.entity_manager.initial_go_fields
		emit_go_create(go_id, kind, go_type, S.my_peer_id, init_fields, false)
	end

	G._rec_go_create_lvl = function(spawner, go_id, go_type)
		local init_fields = spawner.entity_manager and spawner.entity_manager.initial_go_fields
		emit_go_create(go_id, GOKIND.LEVEL, go_type, S.my_peer_id, init_fields, false)
	end

	G._rec_go_set = function(go_obj, obj, field_name)
		local cv = clone_wire_val(go_obj.fields[field_name])
		if not wire_val_equal(obj.fields[field_name], cv) then
			obj.fields[field_name] = cv
			S.tmp_names[1] = field_name
			S.tmp_vals[1] = cv
			emit_go_update_list(go_obj.go_id, 0, S.tmp_names, S.tmp_vals, 1)
			if obj.go_type == "player_mission" and (field_name == "name" or field_name == "xp" or field_name == "using_random_loadout" or field_name == "platform" or field_name == "index") then
				record_player_meta(go_obj.go_id, obj.owner_peer, obj.fields, true)
			end
		end
	end

	G._rec_pred_sync = function(pred, is_sample)
		local session = S.session
		local batched_fn = GameSession.game_object_field_batched
		local owner_fn = GameSession.game_object_owner
		local go_id_fn = EntityAux.go_id
		local go_type_fn = EntityAux.go_type
		local cnames = S.tmp_names
		local cvals = S.tmp_vals
		for unit in pairs(pred) do
			local go_id = go_id_fn(unit)
			local obj = go_id and S.alive_objs[go_id]
			if obj then
				local go_type = go_type_fn(unit) or obj.go_type
				-- 非采样帧跳过远端大怪群（保 N15 帧率），仅即时采集远端玩家/载具/武器等非敌怪实体的离散字段（开火/瞄准/飞扑/入座/血量）
				if is_sample or (raw_type(go_type) ~= "string" or string.sub(go_type, 1, 13) ~= "entity_enemy_") then
					-- 捕获远端两节点之间互迁（如房主迁给另一客机，receiver 不会收到 migrated_to_me/away）
					if is_sample and owner_fn then
						local ok_ow, cur_owner = pcall(owner_fn, session, go_id)
						if ok_ow and cur_owner ~= nil then
							local cur_s = tostring(cur_owner)
							if cur_s ~= "" and cur_s ~= obj.owner_peer then
								emit_go_migrate(go_id, cur_s, obj.owner_peer)
							end
						end
					end
					local farr = SCHEMA.go_fields_arrays[go_type]
					if farr then
						-- 传 false：不干扰 orig_cm_pre 已消费的引擎 only_update_when_changed 标志
						local vals = batched_fn(session, go_id, false)
						if vals then
							local shadow = obj.fields
							local cn = 0
							for bidx = 1, #farr do
								local fname = farr[bidx]
								if fname and (is_sample or not CONTINUOUS_FIELDS[fname]) then
									local raw_v = vals[bidx]
									local old_v = shadow[fname]
									local tv = raw_type(raw_v)
									if tv == "number" or tv == "boolean" or tv == "string" or tv == "nil" then
										if old_v ~= raw_v and not (old_v ~= old_v and raw_v ~= raw_v) then
											shadow[fname] = raw_v
											cn = cn + 1
											cnames[cn] = fname
											cvals[cn] = raw_v
										end
									else
										local cv = clone_wire_val(raw_v)
										if not wire_val_equal(old_v, cv) then
											shadow[fname] = cv
											cn = cn + 1
											cnames[cn] = fname
											cvals[cn] = cv
										end
									end
								end
							end
							if cn > 0 then
								emit_go_update_list(go_id, 1, cnames, cvals, cn)
							end
						end
					end
				end
			end
		end
	end

	G._rec_sg_pre = function(dt)
		local d = raw_type(dt) == "number" and dt or 0
		if d < 0 then d = 0 end
		S.frame = S.frame + 1
		S.sim_time = S.sim_time + d
		local new_ms = floor(S.sim_time * 1000 + 0.5)
		if new_ms < S.t_ms then new_ms = S.t_ms end
		S.t_ms = new_ms
		S.dt_ms = floor(d * 1000 + 0.5)
		S.frame_emitted = false
		S.frame_cpu_sec = 0

		-- 判断本帧是否触发 33.3Hz 连续字段采样及 10s 关键帧
		local need_kf = (not S.initial_kf_done) or (S.sim_time - S.last_kf_time >= CFG.KEYFRAME_INTERVAL)
		S.want_keyframe = need_kf
		if need_kf or (S.sim_time - S.last_sample_time >= CFG.SAMPLE_INTERVAL) then
			S.is_sample_frame = true
			S.last_sample_time = S.sim_time
		else
			S.is_sample_frame = false
		end
	end

	G._rec_sg_post = function()
		if S.is_sample_frame then
			if G.flush_deferred_ctxs then
				G.flush_deferred_ctxs()
			end
			poll_remote_data_objects()
		end
		if S.want_keyframe then
			S.want_keyframe = false
			S.initial_kf_done = true
			write_keyframe()
			S.last_hb_state_t = S.sim_time
			emit_hb_state(true)
		else
			if S.sim_time - (S.last_hb_state_t or -1) >= CFG.HB_STATE_INTERVAL then
				S.last_hb_state_t = S.sim_time
				emit_hb_state(false)
			end
			if S.buf_bytes >= CFG.FLUSH_BYTES then
				flush_buffer()
			end
		end
	end

	-- =========================================================================
	-- 挂钩 foundation 核心类（加载 character_state_machine 时全部已就位）
	-- =========================================================================
	local function hook_foundation()
		if G.foundation_hooked then
			return
		end
		G.foundation_hooked = true

		-- 1. NetworkRouter（init + 5 个 transmit_*）
		local nr = rawget(_G, "NetworkRouter")
		if raw_type(nr) == "table" then
			local orig_nr_init = nr.init
			if raw_type(orig_nr_init) == "function" then
				nr.init = function(self, ...)
					local r1, r2 = orig_nr_init(self, ...)
					if active and S and not S.router then
						local t0 = now_sec()
						local ok, err = pcall(function()
							S.router = self
							wrap_receiver(self)
						end)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_to_all = nr.transmit_to_all
			if raw_type(orig_to_all) == "function" then
				nr.transmit_to_all = function(self, msg, ...)
					local r1, r2 = orig_to_all(self, msg, ...)
					if active and S and self == S.router then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_tx_rpc, self, TMODE.ALL, msg, nil)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_to_others = nr.transmit_to_all_others
			if raw_type(orig_to_others) == "function" then
				nr.transmit_to_all_others = function(self, msg, ...)
					local r1, r2 = orig_to_others(self, msg, ...)
					if active and S and self == S.router then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_tx_rpc, self, TMODE.OTHERS, msg, nil)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_to_except = nr.transmit_to_all_others_except
			if raw_type(orig_to_except) == "function" then
				nr.transmit_to_all_others_except = function(self, except_peer, msg, ...)
					local r1, r2 = orig_to_except(self, except_peer, msg, ...)
					if active and S and self == S.router then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_tx_rpc1, self, TMODE.OTHERS_EXCEPT, msg, except_peer)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_to = nr.transmit_to
			if raw_type(orig_to) == "function" then
				nr.transmit_to = function(self, target_peer, msg, ...)
					local r1, r2 = orig_to(self, target_peer, msg, ...)
					if active and S and self == S.router then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_tx_rpc1, self, TMODE.TO, msg, target_peer)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_to_spec = nr.transmit_to_specified
			if raw_type(orig_to_spec) == "function" then
				nr.transmit_to_specified = function(self, peers, msg, ...)
					local r1, r2 = orig_to_spec(self, peers, msg, ...)
					if active and S and self == S.router and raw_type(peers) == "table" and #peers > 0 then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_tx_rpc, self, TMODE.SPECIFIED, msg, peers)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end
		end

		-- 2. NetworkSessionHandler（捕获 session 实例与主动迁移）
		local nsh = rawget(_G, "NetworkSessionHandler")
		if raw_type(nsh) == "table" then
			local orig_nsh_init = nsh.init
			if raw_type(orig_nsh_init) == "function" then
				nsh.init = function(self, ...)
					local r1, r2 = orig_nsh_init(self, ...)
					if active and S and not S.session then
						S.session = self.session
						if self.my_id then
							S.my_peer_id = tostring(self.my_id)
						end
					end
					return r1, r2
				end
			end

			local orig_nsh_mig = nsh.migrate_game_object
			if raw_type(orig_nsh_mig) == "function" then
				nsh.migrate_game_object = function(self, go_id, new_peer, recv)
					local r1, r2 = orig_nsh_mig(self, go_id, new_peer, recv)
					if active and S and self.session == S.session then
						local t0 = now_sec()
						local ok, err = pcall(emit_go_migrate, go_id, new_peer, nil)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end
		end

		-- 3. EntitySpawner（对象生灭 + 类型反查表）
		local es = rawget(_G, "EntitySpawner")
		if raw_type(es) == "table" then
			local orig_es_init = es.init
			if raw_type(orig_es_init) == "function" then
				es.init = function(self, ...)
					local r1, r2 = orig_es_init(self, ...)
					if active and S and self.network_session == S.session then
						local t0 = now_sec()
						local ok, err = pcall(function()
							S.spawner = self
							build_type_index_lookup(self)
						end)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_create_ent = es.create_entity_game_object
			if raw_type(orig_create_ent) == "function" then
				es.create_entity_game_object = function(self, unit, unit_path, parent_go_id)
					local go_id, go_type = orig_create_ent(self, unit, unit_path, parent_go_id)
					if active and S and self.network_session == S.session then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_go_create_ent, self, go_id, go_type, parent_go_id)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return go_id, go_type
				end
			end

			local orig_create_lvl = es.create_level_entity_game_object
			if raw_type(orig_create_lvl) == "function" then
				es.create_level_entity_game_object = function(self, unit, unit_path, identifier)
					local go_id, go_type = orig_create_lvl(self, unit, unit_path, identifier)
					if active and S and self.network_session == S.session then
						local t0 = now_sec()
						local ok, err = pcall(G._rec_go_create_lvl, self, go_id, go_type)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return go_id, go_type
				end
			end

			local orig_destroy_ent = es._destroy_entity
			if raw_type(orig_destroy_ent) == "function" then
				es._destroy_entity = function(self, unit, skip_world_destroy, destroy_go)
					local go_id = nil
					if active and S and destroy_go and self.network_session == S.session and self.entity_storage then
						go_id = self.entity_storage:go_id(unit)
					end
					local r1, r2 = orig_destroy_ent(self, unit, skip_world_destroy, destroy_go)
					if active and S and destroy_go and go_id and go_id ~= CFG.INVALID_GO_ID then
						local t0 = now_sec()
						local ok, err = pcall(emit_go_destroy, go_id, S.my_peer_id)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end
		end

		-- 4. GameObject（纯数据对象：player_mission、threat_info 等）
		local go_cls = rawget(_G, "GameObject")
		if raw_type(go_cls) == "table" then
			local orig_go_create = go_cls.create
			if raw_type(orig_go_create) == "function" then
				go_cls.create = function(self)
					local r1, r2 = orig_go_create(self)
					if active and S and self.network_session == S.session and self.go_id then
						local t0 = now_sec()
						local ok, err = pcall(emit_go_create, self.go_id, GOKIND.PRE_DEFINED, self.type, S.my_peer_id, self.fields, false)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_go_destroy = go_cls.destroy
			if raw_type(orig_go_destroy) == "function" then
				go_cls.destroy = function(self)
					local go_id = nil
					local was_owned = false
					if active and S and self.network_session == S.session and self.go_id then
						go_id = self.go_id
						local ok_o, own = pcall(self.owned, self)
						was_owned = ok_o and own or false
					end
					local r1, r2 = orig_go_destroy(self)
					if active and S and was_owned and go_id then
						local t0 = now_sec()
						local ok, err = pcall(emit_go_destroy, go_id, S.my_peer_id)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end

			local orig_go_set = go_cls.set
			if raw_type(orig_go_set) == "function" then
				go_cls.set = function(self, field_name, val)
					local r1, r2 = orig_go_set(self, field_name, val)
					if active and S and self.network_session == S.session and self.go_id then
						local obj = S.alive_objs[self.go_id]
						if obj then
							local t0 = now_sec()
							local ok, err = pcall(G._rec_go_set, self, obj, field_name)
							if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
							if not ok then abort_recording(err) end
						end
					end
					return r1, r2
				end
			end

			local orig_go_mig = go_cls.migrate_to
			if raw_type(orig_go_mig) == "function" then
				go_cls.migrate_to = function(self, peer_id)
					local r1, r2 = orig_go_mig(self, peer_id)
					if active and S and self.network_session == S.session and self.go_id then
						local t0 = now_sec()
						local ok, err = pcall(emit_go_migrate, self.go_id, peer_id, S.my_peer_id)
						if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
						if not ok then abort_recording(err) end
					end
					return r1, r2
				end
			end
		end

		-- 5. GameObjectFieldsReplicator.write_fields（本地 master 字段增量）
		local function record_master_ctx_fields(replicator, ctx, sample)
			local go_id = ctx.go_id
			local obj = go_id and S.alive_objs[go_id]
			if not obj then
				return
			end
			local state = ctx.state
			local nfields = ctx.network_fields
			if raw_type(state) ~= "table" or raw_type(nfields) ~= "table" then
				return
			end
			local shadow = obj.fields
			local conv_ctx = replicator.conversion_context
			local cnames = S.tmp_names
			local cvals = S.tmp_vals
			local cn = 0
			local skipped_cont = false
			local need_pose_flush = false
			for i = 1, #nfields do
				local fname = nfields[i].name
				local allow_field = sample or not CONTINUOUS_FIELDS[fname]
				if not allow_field and fname == "heat" then
					-- 电弧枪/热能武器 heat 过零边沿（0 <-> >0）立即放行，消除短蓄力漏触发与停音延迟
					local rv_h = state.heat
					local ov_h = shadow.heat
					if raw_type(rv_h) == "number" and ((ov_h == nil or ov_h == 0) ~= (rv_h == 0)) then
						allow_field = true
					end
				end
				if allow_field then
					local raw_v = state[fname]
					local ck = SCHEMA.field_conv_kind[fname]
					local wire_v
					if not ck then
						wire_v = raw_v
					else
						wire_v = state_val_to_wire_shadow(fname, raw_v, conv_ctx)
					end
					local old_v = shadow[fname]
					if not wire_val_equal(old_v, wire_v) then
						local stored = ck and wire_v or clone_wire_val(wire_v)
						shadow[fname] = stored
						cn = cn + 1
						cnames[cn] = fname
						cvals[cn] = stored
						if not sample and ((fname == "has_collided" and stored == true) or (fname == "firing_auto" and stored == true)) then
							need_pose_flush = true
						end
					end
				else
					skipped_cont = true
				end
			end
			if skipped_cont then
				S.deferred_ctxs[ctx] = replicator
			elseif sample then
				S.deferred_ctxs[ctx] = nil
			end
			if cn > 0 then
				-- 先写出当前离散变更，若命中撞击/连射边沿则紧接着冲刷本单位/持枪者连续位姿（注意：先 emit 再 flush 防复用 S.tmp_names/vals 冲突）
				emit_go_update_list(go_id, 0, cnames, cvals, cn)
				if need_pose_flush and G._flush_deferred_for_goid then
					local w_gid = shadow.wielder
					if raw_type(w_gid) ~= "number" then w_gid = nil end
					G._flush_deferred_for_goid(go_id, w_gid)
				end
			end
		end

		local function flush_deferred_for_goid(gid1, gid2)
			if not S or not next(S.deferred_ctxs) then
				return
			end
			-- 用独立临时数组收集匹配 ctx，避免在 pairs 遍历中修改 S.deferred_ctxs 或递归覆盖 tmp_names
			local to_flush = G._tmp_flush_ctxs
			if not to_flush then
				to_flush = {}
				G._tmp_flush_ctxs = to_flush
			end
			local n = 0
			for ctx, rep in pairs(S.deferred_ctxs) do
				local cg = ctx.go_id
				if cg == gid1 or (gid2 ~= nil and cg == gid2) then
					n = n + 1
					to_flush[n] = ctx
					to_flush[n + 1] = rep
					n = n + 1
				end
			end
			if n == 0 then return end
			for i = 1, n, 2 do
				local ctx = to_flush[i]
				local rep = to_flush[i + 1]
				to_flush[i] = nil
				to_flush[i + 1] = nil
				S.deferred_ctxs[ctx] = nil
				local cg = ctx.go_id
				local obj = cg and S.alive_objs[cg]
				if obj and obj.owner_peer == S.my_peer_id then
					record_master_ctx_fields(rep, ctx, true)
				end
			end
		end

		G._flush_deferred_for_goid = flush_deferred_for_goid

		local function flush_deferred_ctxs()
			if not S or not next(S.deferred_ctxs) then
				return
			end
			local pending = S.deferred_ctxs
			S.deferred_ctxs = {}
			for ctx, rep in pairs(pending) do
				local go_id = ctx.go_id
				local obj = go_id and S.alive_objs[go_id]
				if obj and obj.owner_peer == S.my_peer_id then
					record_master_ctx_fields(rep, ctx, true)
				end
			end
		end

		G.flush_deferred_ctxs = flush_deferred_ctxs

		local gofr = rawget(_G, "GameObjectFieldsReplicator")
		if raw_type(gofr) == "table" and raw_type(gofr.write_fields) == "function" then
			local orig_write = gofr.write_fields
			gofr.write_fields = function(self, ctx)
				local r1, r2 = orig_write(self, ctx)
				if not active or not S or self.network_session ~= S.session then
					return r1, r2
				end
				local state = ctx.state
				local sample = S.is_sample_frame
				if not sample and raw_type(state) == "table" and CONTINUOUS_ONLY_COMPS[rawget(state, "component_name")] then
					-- 纯连续组件在非采样帧 O(1) 跳过，并登记待采样（防止 use_dirty_optimization 漏记末帧静止值）
					S.deferred_ctxs[ctx] = self
					return r1, r2
				end
				local go_id = ctx.go_id
				if not go_id or not S.alive_objs[go_id] then
					return r1, r2
				end
				local t0 = now_sec()
				local ok, err = pcall(record_master_ctx_fields, self, ctx, sample)
				if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
				if not ok then abort_recording(err) end
				return r1, r2
			end
		end

		-- 6. ComponentManager.pre_update（多人局：采集远端 prediction_units 批量字段增量）
		local cm = rawget(_G, "ComponentManager")
		if raw_type(cm) == "table" and raw_type(cm.pre_update) == "function" then
			local orig_cm_pre = cm.pre_update
			cm.pre_update = function(self, dt)
				local r1, r2 = orig_cm_pre(self, dt)
				if not active or not S then
					return r1, r2
				end
				local nsh_inst = self.network_session_handler
				if not nsh_inst or nsh_inst:get_network_session() ~= S.session then
					return r1, r2
				end
				local pred = self.entity_manager and self.entity_manager:get_all_prediction_units()
				if not pred or next(pred) == nil then
					return r1, r2 -- 单人局 prediction_units 为空，立即返回零开销
				end
				local t0 = now_sec()
				local ok, err = pcall(G._rec_pred_sync, pred, S.is_sample_frame)
				if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
				if not ok then abort_recording(err) end
				return r1, r2
			end
		end
	end

	-- =========================================================================
	-- 延迟挂钩 StateGame（StateGame 在 character_state_machine 之后才加载）
	-- =========================================================================
	local function hook_state_game()
		local sg = rawget(_G, "StateGame")
		if raw_type(sg) ~= "table" or rawget(sg, "_netrec_hooked") then
			return
		end
		rawset(sg, "_netrec_hooked", true)

		local orig_enter = sg.on_enter
		if raw_type(orig_enter) == "function" then
			sg.on_enter = function(self, params, ...)
				local ok_s, err_s = pcall(start_session, self, params)
				if not ok_s then
					abort_recording(err_s)
				end
				local r1, r2 = orig_enter(self, params, ...)
				if active and S and S.state_game == self then
					-- 保底确保 session / router / spawner 引用就位
					pcall(function()
						if not S.session then S.session = self.network_session end
						if not S.router and self.network_router then
							S.router = self.network_router
							wrap_receiver(self.network_router)
						end
						if not S.spawner and self.entity_spawner then
							S.spawner = self.entity_spawner
							build_type_index_lookup(self.entity_spawner)
						end
					end)
				end
				return r1, r2
			end
		end

		local orig_exit = sg.on_exit
		if raw_type(orig_exit) == "function" then
			sg.on_exit = function(self, ...)
				local r1, r2 = orig_exit(self, ...)
				if active and S and S.state_game == self then
					finish_session("on_exit")
				end
				return r1, r2
			end
		end

		local orig_pre = sg.pre_update
		if raw_type(orig_pre) == "function" then
			sg.pre_update = function(self, dt, ...)
				if active and S and S.state_game == self then
					local alive = rawget(_G, "HellBoxAlive")
					local alive_off = raw_type(alive) == "table" and (raw_type(alive.live_off) == "function" and alive.live_off
						or (raw_type(alive.off) == "function" and alive.off)) or nil
					if alive_off and alive_off() then
						pcall(finish_session, "hellbox_closed")
						return orig_pre(self, dt, ...)
					end
					local t0 = now_sec()
					local ok, err = pcall(G._rec_sg_pre, dt)
					if S then S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0) end
					if not ok then abort_recording(err) end
				end
				return orig_pre(self, dt, ...)
			end
		end

		local orig_post = sg.post_update
		if raw_type(orig_post) == "function" then
			sg.post_update = function(self, dt, ...)
				local r1, r2 = orig_post(self, dt, ...)
				if active and S and S.state_game == self then
					local t0 = now_sec()
					local ok, err = pcall(G._rec_sg_post)
					if S then
						S.frame_cpu_sec = S.frame_cpu_sec + (now_sec() - t0)
						local fms = S.frame_cpu_sec * 1000
						S.perf_measured_frames = S.perf_measured_frames + 1
						S.perf_total_ms = S.perf_total_ms + fms
						if fms > S.perf_max_ms then
							S.perf_max_ms = fms
						end
						S.frame_cpu_sec = 0
					end
					if not ok then abort_recording(err) end
				end
				return r1, r2
			end
		end
	end

	-- 兜底：若游戏在局内被直接 shutdown，保证正常收尾关文件
	local sd = rawget(_G, "shutdown")
	if raw_type(sd) == "function" and not G.shutdown_hooked then
		G.shutdown_hooked = true
		rawset(_G, "shutdown", function(...)
			local r1, r2 = sd(...)
			if active then
				finish_session("shutdown")
			end
			return r1, r2
		end)
	end

	pcall(hook_foundation)
	pcall(hook_state_game)

	-- WorldManager.update 仅用于在 StateGame 延迟加载完成后补挂一次钩子，挂完后置标志直通
	local wm = rawget(_G, "WorldManager")
	if raw_type(wm) == "table" and raw_type(wm.update) == "function" and not G.wm_hooked then
		G.wm_hooked = true
		local orig_wm = wm.update
		wm.update = function(self, ...)
			if not G.sg_done then
				pcall(hook_state_game)
				local sg = rawget(_G, "StateGame")
				if raw_type(sg) == "table" and rawget(sg, "_netrec_hooked") then
					G.sg_done = true
				end
			end
			return orig_wm(self, ...)
		end
	end
end
