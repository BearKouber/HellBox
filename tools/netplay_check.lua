-- =============================================================================
-- HellBox NetPlay 离线校验工具（直接运行真正的 mod/src/netplay.lua，jit.off()）
-- 校验项：
--   1. 全量 128 条原版 RPC 分类表完整性检查（对照 lua__generated__network_messages.lua）
--   2. C-netrec/delivery/sample.nrec 解析、顺序播放、VirtualGameSession 接口与 peer 防碰撞
--   3. sample.nrec 多次前后随机 Seek 与顺序播放逐对象逐字段严格等价性断言
--   4. 综合合成 .nrec：藏不删恢复、残骸恢复、动态实体复活依赖序、瞬态对象零折腾、
--      Section 2 全字段补发、A/B/C 三类 RPC 过滤、以及无 NEND 崩溃残档扫描恢复
--   5. 战斗强度与关键时刻分帧扫描器（IntensityScanner）：真录像一次扫 vs 分帧扫等价性、
--      杀怪/战备/开火/关键时刻/单向关卡首变时刻/耗时校验，并支持导出 intensity.txt
--   6. 需求 1（尸体同步+潜兵倒地缓冲+跳过死前动画）与需求 2（单向关卡物件按需恢复不白换）+
--      全 4 类关键时刻标记（death/objective/reinforce/extract）综合闭环
-- =============================================================================

if jit and jit.off then
	jit.off()
end

local floor = math.floor
local frexp = math.frexp
local abs = math.abs
local schar = string.char
local sformat = string.format
local tconcat = table.concat
local tsort = table.sort

local NETPLAY_PATH = arg[1] or "P:/Claude/HellBox-netrec/mod/src/netplay.lua"
local SAMPLE_PATH = arg[2] or "P:/Claude/Neuro/.work/replay-probe/C-netrec/delivery/sample.nrec"
local NETMSG_PATH = arg[3] or "P:/Claude/Helldivers/mod/lua_src/lua__generated__network_messages.lua"
local INTENSITY_OUT_PATH = arg[4] -- 可选：将真录像每秒强度与关键时刻写入文件

local passed = 0
local failed = 0

local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
		error("ASSERT FAILED: " .. tostring(msg), 2)
	end
end

local function section(title)
	print("\n============================================================")
	print("  " .. title)
	print("============================================================")
end

-- 加载真正的 mod/src/netplay.lua
dofile(NETPLAY_PATH)
local Core = _G.HellBoxNetPlayCore
check(type(Core) == "table", "mod/src/netplay.lua 未导出 HellBoxNetPlayCore")
print(sformat("[OK] 已加载 %s (jit.status=%s)", NETPLAY_PATH, tostring(jit and jit.status and jit.status())))

-- 工具：深拷贝 vsession.objects 快照与逐字段比对
local function snapshot_objects(objs)
	local snap = {}
	for gid, obj in pairs(objs) do
		local fcopy = {}
		for k, v in pairs(obj.fields) do
			fcopy[k] = Core.clone_shadow(v)
		end
		snap[gid] = {
			go_id = obj.go_id,
			kind = obj.kind,
			go_type = obj.go_type,
			owner_peer = obj.owner_peer,
			fields = fcopy,
		}
	end
	return snap
end

local function count_keys(t)
	local c = 0
	for _ in pairs(t) do c = c + 1 end
	return c
end

local function assert_objects_equal(actual, expected, label)
	local ac, ec = count_keys(actual), count_keys(expected)
	check(ac == ec, sformat("%s: 对象数不一致 actual=%d expected=%d", label, ac, ec))
	for gid, eobj in pairs(expected) do
		local aobj = actual[gid]
		check(aobj ~= nil, sformat("%s: 缺少 go_id=%d", label, gid))
		check(aobj.kind == eobj.kind, sformat("%s: go_id=%d kind 不一致", label, gid))
		check(aobj.go_type == eobj.go_type, sformat("%s: go_id=%d go_type 不一致 (%s vs %s)", label, gid, tostring(aobj.go_type), tostring(eobj.go_type)))
		check(aobj.owner_peer == eobj.owner_peer, sformat("%s: go_id=%d owner_peer 不一致 (%s vs %s)", label, gid, tostring(aobj.owner_peer), tostring(eobj.owner_peer)))
		local afc, efc = count_keys(aobj.fields), count_keys(eobj.fields)
		check(afc == efc, sformat("%s: go_id=%d 字段数不一致 (%d vs %d)", label, gid, afc, efc))
		for k, ev in pairs(eobj.fields) do
			local av = aobj.fields[k]
			check(Core.shadow_equal(av, ev), sformat("%s: go_id=%d 字段 %s 不一致", label, gid, tostring(k)))
		end
	end
end

-- =============================================================================
-- 校验 1：全量 128 条原版 RPC 分类表核对
-- =============================================================================
section("校验 1：全量 128 条原版 RPC 分类核对")
local net_msgs = dofile(NETMSG_PATH)
local vanilla_cnt = 0
local cat_counts = {}
for rpc_name in pairs(net_msgs) do
	vanilla_cnt = vanilla_cnt + 1
	local cls = Core.RPC_CLASS[rpc_name]
	check(cls ~= nil, "RPC_CLASS 漏分类: " .. tostring(rpc_name))
	cat_counts[cls] = (cat_counts[cls] or 0) + 1
end
local extra_cnt = 0
for rpc_name in pairs(Core.RPC_CLASS) do
	if not net_msgs[rpc_name] then
		extra_cnt = extra_cnt + 1
		io.stderr:write("[WARN] RPC_CLASS 多出未知项: " .. tostring(rpc_name) .. "\n")
	end
end
check(vanilla_cnt == 128, "原版 RPC 总数应为 128，实际=" .. tostring(vanilla_cnt))
check(extra_cnt == 0, "RPC_CLASS 不应存在拼错或多余条目，实际=" .. tostring(extra_cnt))
print(sformat("[OK] 全部 %d 条原版 RPC 100%% 覆盖：state=%d, mission_done=%d, state_live_only=%d, oneshot=%d, block=%d",
	vanilla_cnt,
	cat_counts.state or 0,
	cat_counts.mission_done or 0,
	cat_counts.state_live_only or 0,
	cat_counts.oneshot or 0,
	cat_counts.block or 0
))

-- =============================================================================
-- 校验 2 & 3：sample.nrec 解析、顺序播放与任意前后 Seek 逐字段等价校验
-- =============================================================================
section("校验 2 & 3：sample.nrec 解析 + 顺序播放 + 前后 Seek 逐字段比对")
local sample, serr = Core.NrecFile.open(SAMPLE_PATH)
check(sample ~= nil, "无法打开 sample.nrec: " .. tostring(serr))
print(sformat(
	"Header: ver=%d seed=%d pg_seed=%d planet=%q region=%d reward=%d is_server=%s dur=%dms frames=%d has_footer=%s kfs=%d dict=%d roster=%d",
	sample.header.version,
	sample.header.mission_seed,
	sample.header.provinggrounds_seed,
	sample.header.planet_name,
	sample.header.planet_region,
	sample.header.planet_reward,
	tostring(sample.header.is_server),
	sample.duration_ms,
	sample.total_frames,
	tostring(sample.has_footer),
	#sample.kf_index,
	#sample.dict,
	#sample.roster
))
if sample.footer then
	local c = sample.footer.counts
	print(sformat(
		"Footer counts: dict=%d frame=%d create=%d update=%d destroy=%d migrate=%d rpc=%d kf=%d pmeta=%d end_reason=%q",
		c.dict_add, c.frame, c.go_create, c.go_update, c.go_destroy, c.go_migrate, c.rpc, c.keyframe, c.player_meta, sample.footer.end_reason
	))
end
for i = 1, #sample.kf_index do
	local k = sample.kf_index[i]
	print(sformat("  KF#%d: t_ms=%d frame=%d offset=%d", k.kf_index, k.t_ms, k.frame, k.file_offset))
end

-- 收集一批有代表性的校验时间点（0、每个关键帧、关键帧前后与中点、末尾）
local probe_set = { [0] = true, [sample.duration_ms] = true }
for i = 1, #sample.kf_index do
	local t = sample.kf_index[i].t_ms
	probe_set[t] = true
	if t > 50 then probe_set[t - 50] = true end
	if t + 50 <= sample.duration_ms then probe_set[t + 50] = true end
	if i < #sample.kf_index then
		probe_set[floor((t + sample.kf_index[i + 1].t_ms) / 2)] = true
	end
end
if sample.duration_ms >= 200 then
	probe_set[floor(sample.duration_ms * 0.25)] = true
	probe_set[floor(sample.duration_ms * 0.5)] = true
	probe_set[floor(sample.duration_ms * 0.75)] = true
end
local probe_times = {}
for t in pairs(probe_set) do probe_times[#probe_times + 1] = t end
tsort(probe_times)

-- 2a. 顺序播放采基准快照（故意把 real_my_peer 设成 host_peer_id 测试同账号自播防撞车）
local seq_snaps = {}
local seq_rpc_log = {}
local seq_player = Core.ReplayPlayer.new(sample, {
	real_my_peer = sample.header.host_peer_id ~= "" and sample.header.host_peer_id or "self_peer",
	fields_arrays = {
		entity_enemy_health_navmesh_mover_status = { "unit_path", "position", "rotation", "hitpoints" },
	},
	adapter = {
		on_rpc = function(rname, sender, args, n)
			seq_rpc_log[#seq_rpc_log + 1] = { rname = rname, sender = sender, n = n }
		end,
	},
})

for i = 1, #probe_times do
	local t = probe_times[i]
	seq_player.time_ms = t
	seq_player:pump_until(t)
	seq_snaps[t] = snapshot_objects(seq_player.vsession.objects)
	-- 校验每个存活对象在 VirtualGameSession 中恒为 owned == false 且不撞 real_my_peer
	for gid in pairs(seq_player.vsession.objects) do
		check(seq_player.vsession:game_object_owned(gid) == false, "owned 必须恒为 false")
		check(seq_player.vsession:game_object_owner(gid) ~= seq_player.vsession.my_peer, "owner_peer 不得与本机 peer 碰撞")
	end
end
-- 顺带验证 game_object_field_batched dirty 语义
do
	local any_gid = next(seq_player.vsession.objects)
	if any_gid then
		local obj = seq_player.vsession.objects[any_gid]
		local farr = {}
		for fname in pairs(obj.fields) do farr[#farr + 1] = fname end
		seq_player.vsession.fields_arrays[obj.go_type] = farr
		obj.dirty = true
		local b1 = seq_player.vsession:game_object_field_batched(any_gid, false)
		check(b1 ~= nil and obj.dirty == true, "batched(false) 不应清 dirty")
		local b2 = seq_player.vsession:game_object_field_batched(any_gid, true)
		check(b2 ~= nil and obj.dirty == false, "batched(true) 应读出并清 dirty")
		local b3 = seq_player.vsession:game_object_field_batched(any_gid, true)
		check(b3 == nil, "dirty=false 时 batched(true) 应返回 nil")
	end
end

print(sformat(
	"[OK] sample.nrec 顺序播放完成：records=%d create=%d update=%d destroy=%d migrate=%d rpc_ok=%d rpc_block=%d%s",
	seq_player.stats.records_consumed,
	seq_player.stats.go_created,
	seq_player.stats.go_updated,
	seq_player.stats.go_destroyed,
	seq_player.stats.go_migrated,
	seq_player.stats.rpc_dispatched,
	seq_player.stats.rpc_blocked,
	(not seq_player.is_server_rec) and sformat(
		" rpc_client_to_drop=%d rpc_client_dedup=%d rpc_client_master_only=%d",
		seq_player.stats.rpc_client_to_dropped or 0,
		seq_player.stats.rpc_client_deduped or 0,
		seq_player.stats.rpc_client_master_only or 0
	) or ""
))
if sample.footer then
	check(seq_player.stats.go_created == sample.footer.counts.go_create, "go_create 计数与 Footer 一致")
	check(seq_player.stats.go_updated == sample.footer.counts.go_update, "go_update 计数与 Footer 一致")
	check(seq_player.stats.go_destroyed == sample.footer.counts.go_destroy, "go_destroy 计数与 Footer 一致")
	check(seq_player.stats.go_migrated == sample.footer.counts.go_migrate, "go_migrate 计数与 Footer 一致")
	local rpc_accounted = seq_player.stats.rpc_dispatched
		+ seq_player.stats.rpc_blocked
		+ (seq_player.stats.rpc_client_to_dropped or 0)
		+ (seq_player.stats.rpc_client_deduped or 0)
		+ (seq_player.stats.rpc_client_master_only or 0)
	check(rpc_accounted == sample.footer.counts.rpc, "RPC 总数与 Footer 一致")
end

-- 2b. 构造乱序前后跳序列（尾→头→中→尾→前→后→各关键帧），逐时刻比对
local seek_schedule = {}
for i = #probe_times, 1, -1 do seek_schedule[#seek_schedule + 1] = probe_times[i] end
for i = 1, #probe_times do seek_schedule[#seek_schedule + 1] = probe_times[i] end
-- 再加几跳跨度大的来回折返
seek_schedule[#seek_schedule + 1] = probe_times[#probe_times]
seek_schedule[#seek_schedule + 1] = probe_times[1]
seek_schedule[#seek_schedule + 1] = probe_times[floor((#probe_times + 1) / 2)]

for i = 1, #seek_schedule do
	local t = seek_schedule[i]
	seq_player:seek(t)
	assert_objects_equal(seq_player.vsession.objects, seq_snaps[t], sformat("sample.nrec Seek#%d(t=%dms)", i, t))
end
print(sformat("[OK] sample.nrec 共完成 %d 次前进/后退 Seek，全部对象与字段 100%% 逐字段一致！", #seek_schedule))
seq_player:close()

-- =============================================================================
-- 校验 4：综合合成 .nrec（藏不删、残骸恢复、动态复活依赖序、瞬态零折腾、Section 2、残档恢复）
-- =============================================================================
section("校验 4：综合合成 .nrec（全机制闭环 + 崩溃残档恢复）")

-- 极简 .nrec v1 编码器（仅用于构造内存测试样本）
local function enc_u8(v) return schar(v % 256) end
local function enc_u16le(v) return schar(v % 256, floor(v / 256) % 256) end
local function enc_u32le(v)
	local b1 = v % 256; v = floor(v / 256)
	local b2 = v % 256; v = floor(v / 256)
	local b3 = v % 256; v = floor(v / 256)
	local b4 = v % 256
	return schar(b1, b2, b3, b4)
end
local function enc_u64le(v)
	local lo = v % 4294967296
	local hi = floor(v / 4294967296)
	return enc_u32le(lo) .. enc_u32le(hi)
end
local function enc_uvarint(v)
	local out = {}
	while v >= 128 do
		out[#out + 1] = schar((v % 128) + 128)
		v = floor(v / 128)
	end
	out[#out + 1] = schar(v)
	return tconcat(out)
end
local function enc_svarint(v)
	if v >= 0 then return enc_uvarint(v * 2) end
	return enc_uvarint((-v * 2) - 1)
end
local function enc_raw_str(s) return enc_uvarint(#s) .. s end
local function enc_f32le(x)
	if x == 0 then return "\0\0\0\0" end
	local sign = 0
	if x < 0 then sign = 128; x = -x end
	local m, e = frexp(x)
	local exp = e + 126
	local mant = floor((m * 2 - 1) * 8388608 + 0.5)
	if mant >= 8388608 then mant = 0; exp = exp + 1 end
	local b1 = mant % 256
	local b2 = floor(mant / 256) % 256
	local b3 = (floor(mant / 65536) % 128) + (exp % 2) * 128
	local b4 = sign + floor(exp / 2)
	return schar(b1, b2, b3, b4)
end
local function enc_f64le(x)
	if x == 0 then return "\0\0\0\0\0\0\0\0" end
	local sign = 0
	if x < 0 then sign = 128; x = -x end
	local m, e = frexp(x)
	local exp = e + 1022
	local mant = floor((m * 2 - 1) * 4503599627370496 + 0.5)
	local b = {}
	for i = 1, 6 do b[i] = mant % 256; mant = floor(mant / 256) end
	b[7] = (mant % 16) + (exp % 16) * 16
	b[8] = sign + floor(exp / 16)
	return schar(b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8])
end

local function build_synthetic_nrec()
	local chunks = {}
	local cur_len = 0
	local function push(s) chunks[#chunks + 1] = s; cur_len = cur_len + #s end
	local function emit_rec(rtype, payload)
		local off = cur_len
		push(enc_u8(rtype) .. enc_uvarint(#payload) .. payload)
		return off
	end

	-- Header
	local hbody = enc_u32le(1700000000)
		.. enc_f64le(10.5)
		.. enc_u16le(30)
		.. enc_u32le(10000)
		.. enc_u32le(123456) -- mission_seed
		.. enc_u32le(0) -- provinggrounds_seed=0 -> must map to nil
		.. enc_u16le(2) -- region
		.. enc_u32le(0) -- reward
		.. enc_u8(4) -- is_server=true
		.. enc_raw_str("planet_test")
		.. enc_raw_str("gid_test")
		.. enc_raw_str("peer_host")
		.. enc_raw_str("peer_host")
		.. enc_raw_str("rev1") .. enc_raw_str("gh1") .. enc_raw_str("eh1") .. enc_raw_str("win32")
		.. enc_u8(1)
		.. enc_u8(1) .. enc_u8(2) .. enc_u32le(50000) .. enc_raw_str("HostHero") .. enc_raw_str("peer_host") .. enc_raw_str("win32")
	push("NREC" .. enc_u16le(1) .. enc_u16le(0) .. enc_u32le(#hbody) .. hbody)

	local dict_map = {}
	local dict_list = {}
	local function sid(str)
		if str == "" then return 0 end
		local id = dict_map[str]
		if not id then
			id = #dict_list + 1
			dict_list[id] = str
			dict_map[str] = id
			emit_rec(Core.REC.DICT_ADD, enc_uvarint(id) .. enc_raw_str(str))
		end
		return id
	end

	local function enc_val(v)
		if v == nil then return enc_u8(0x00)
		elseif v == false then return enc_u8(0x01)
		elseif v == true then return enc_u8(0x02)
		elseif type(v) == "number" then
			if floor(v) == v and v >= -2147483648 and v <= 2147483647 then
				return enc_u8(0x03) .. enc_svarint(v)
			end
			return enc_u8(0x05) .. enc_f32le(v)
		elseif type(v) == "string" then
			return enc_u8(0x07) .. enc_uvarint(sid(v))
		elseif type(v) == "table" and v._nt == "v3" then
			return enc_u8(0x08) .. enc_f32le(v.x) .. enc_f32le(v.y) .. enc_f32le(v.z)
		elseif type(v) == "table" and v._nt == "q" then
			return enc_u8(0x09) .. enc_f32le(v.x) .. enc_f32le(v.y) .. enc_f32le(v.z) .. enc_f32le(v.w)
		elseif type(v) == "table" then
			local parts = { enc_u8(0x0B), enc_uvarint(#v) }
			for i = 1, #v do parts[#parts + 1] = enc_val(v[i]) end
			return tconcat(parts)
		end
		error("unsupported val")
	end

	local function emit_frame(t_ms, frame, dt_ms)
		emit_rec(Core.REC.FRAME, enc_uvarint(t_ms) .. enc_uvarint(frame) .. enc_uvarint(dt_ms or 16))
	end
	local function emit_create(gid, kind, gtype, owner, fields)
		local keys = {}
		for k in pairs(fields) do keys[#keys + 1] = k end
		tsort(keys)
		local gt_id, ow_id = sid(gtype), sid(owner)
		local k_ids = {}
		for i = 1, #keys do k_ids[i] = sid(keys[i]) end
		-- 预注册字符串值
		local v_encs = {}
		for i = 1, #keys do v_encs[i] = enc_val(fields[keys[i]]) end
		local p = { enc_uvarint(gid), enc_u8(kind), enc_uvarint(gt_id), enc_uvarint(ow_id), enc_uvarint(#keys) }
		for i = 1, #keys do p[#p + 1] = enc_uvarint(k_ids[i]) .. v_encs[i] end
		emit_rec(Core.REC.GO_CREATE, tconcat(p))
	end
	local function emit_update(gid, kv)
		local k_ids, v_encs = {}, {}
		for i = 1, #kv do
			k_ids[i] = sid(kv[i][1])
			v_encs[i] = enc_val(kv[i][2])
		end
		local p = { enc_uvarint(gid), enc_u8(0), enc_uvarint(#kv) }
		for i = 1, #kv do p[#p + 1] = enc_uvarint(k_ids[i]) .. v_encs[i] end
		emit_rec(Core.REC.GO_UPDATE, tconcat(p))
	end
	local function emit_destroy(gid, peer)
		local pid = sid(peer)
		emit_rec(Core.REC.GO_DESTROY, enc_uvarint(gid) .. enc_uvarint(pid))
	end
	local function emit_migrate(gid, newp, oldp)
		local np, op = sid(newp), sid(oldp)
		emit_rec(Core.REC.GO_MIGRATE, enc_uvarint(gid) .. enc_uvarint(np) .. enc_uvarint(op))
	end
	local function emit_rpc(sender, rname, args)
		local sp, rn = sid(sender), sid(rname)
		local a_encs = {}
		for i = 1, #args do a_encs[i] = enc_val(args[i]) end
		local p = { enc_u8(0), enc_u8(0), enc_uvarint(sp), enc_uvarint(rn), enc_uvarint(0), enc_uvarint(#args) }
		for i = 1, #args do p[#p + 1] = a_encs[i] end
		emit_rec(Core.REC.RPC, tconcat(p))
	end
	local kfs = {}
	local function emit_kf(kidx, t_ms, frame, objs_arr, s2)
		-- 预 intern 所有用到的字符串
		for i = 1, #objs_arr do
			local o = objs_arr[i]
			sid(o.go_type); sid(o.owner_peer)
			for k, v in pairs(o.fields) do
				sid(k)
				if type(v) == "string" then sid(v) end
			end
		end
		if s2 and s2.gren then
			for i = 1, #s2.gren do sid(s2.gren[i][2]) end
		end
		local p = { "KFRM", enc_uvarint(kidx), enc_uvarint(t_ms), enc_uvarint(frame), enc_uvarint(#objs_arr) }
		for i = 1, #objs_arr do
			local o = objs_arr[i]
			local ks = {}
			for k in pairs(o.fields) do ks[#ks + 1] = k end
			tsort(ks)
			p[#p + 1] = enc_uvarint(o.go_id) .. enc_u8(o.kind) .. enc_uvarint(sid(o.go_type)) .. enc_uvarint(sid(o.owner_peer)) .. enc_uvarint(#ks)
			for j = 1, #ks do
				p[#p + 1] = enc_uvarint(sid(ks[j])) .. enc_val(o.fields[ks[j]])
			end
		end
		-- Section 2
		s2 = s2 or {}
		local dl = s2.dl or {}; p[#p + 1] = enc_uvarint(#dl)
		for i = 1, #dl do p[#p + 1] = enc_uvarint(dl[i]) end
		local fh = s2.fh or {}; p[#p + 1] = enc_uvarint(#fh)
		for i = 1, #fh do p[#p + 1] = enc_uvarint(fh[i]) end
		local st = s2.strat or {}; p[#p + 1] = enc_uvarint(#st)
		for i = 1, #st do
			local e = st[i]
			p[#p + 1] = enc_uvarint(e[1]) .. enc_u8(e[2]) .. enc_uvarint(e[3]) .. enc_u8(e[4]) .. enc_f32le(e[5])
		end
		local gr = s2.gren or {}; p[#p + 1] = enc_uvarint(#gr)
		for i = 1, #gr do p[#p + 1] = enc_uvarint(gr[i][1]) .. enc_uvarint(sid(gr[i][2])) end
		local ms = s2.mstate or {}; p[#p + 1] = enc_uvarint(#ms)
		for i = 1, #ms do p[#p + 1] = enc_uvarint(ms[i][1]) .. enc_u8(ms[i][2]) end
		local an = s2.anim or {}; p[#p + 1] = enc_uvarint(#an)
		for i = 1, #an do p[#p + 1] = enc_uvarint(an[i][1]) .. enc_val(an[i][2]) end
		local ex = s2.extract or {}; p[#p + 1] = enc_uvarint(#ex)
		for i = 1, #ex do p[#p + 1] = enc_uvarint(ex[i][1]) .. enc_f32le(ex[i][2]) .. enc_f32le(ex[i][3]) end
		local fo = s2.fortify or {}; p[#p + 1] = enc_uvarint(#fo)
		for i = 1, #fo do
			local e = fo[i]
			p[#p + 1] = enc_uvarint(e[1]) .. enc_uvarint(e[2]) .. enc_uvarint(e[3]) .. enc_u8(e[4]) .. enc_f32le(e[5])
		end
		local ph = s2.patrol or {}; p[#p + 1] = enc_uvarint(#ph)
		for i = 1, #ph do p[#p + 1] = enc_f32le(ph[i][1]) .. enc_f32le(ph[i][2]) .. enc_uvarint(ph[i][3]) end
		local ef = (s2.pg_time and 1 or 0) + (s2.respawn and 2 or 0) + (s2.cam and 4 or 0)
		p[#p + 1] = enc_u8(ef)
		if s2.pg_time then p[#p + 1] = enc_f32le(s2.pg_time) end
		if s2.respawn then p[#p + 1] = enc_f32le(s2.respawn[1]) .. enc_f32le(s2.respawn[2]) .. enc_f32le(s2.respawn[3]) end
		if s2.cam then p[#p + 1] = enc_f32le(s2.cam[1]) .. enc_f32le(s2.cam[2]) .. enc_f32le(s2.cam[3]) end

		local off = emit_rec(Core.REC.KEYFRAME, tconcat(p))
		kfs[#kfs + 1] = { kidx = kidx, t_ms = t_ms, frame = frame, off = off }
	end

	-- t=0: 创建 player_mission(10), 关卡虫巢(20, id=777), 敌人(30), 附着武器(31, parent=30)
	emit_frame(0, 1)
	emit_create(10, 0, "player_mission", "peer_host", { index = 1, xp = 50000, avatar_unit = 65535 })
	emit_create(20, 2, "level_entity_destroy_objective", "peer_host", { identifier = 777, hitpoints = 100, constitution = 0 })
	emit_create(30, 1, "entity_enemy", "peer_host", { unit_path = 5, hitpoints = 50, constitution = 0, position = { _nt = "v3", x = 1, y = 2, z = 0 } })
	emit_create(31, 3, "entity_weapon", "peer_host", { unit_path = 9, parent_go_id = 30 })
	emit_kf(0, 0, 1, {
		{ go_id = 10, kind = 0, go_type = "player_mission", owner_peer = "peer_host", fields = { index = 1, xp = 50000, avatar_unit = 65535 } },
		{ go_id = 20, kind = 2, go_type = "level_entity_destroy_objective", owner_peer = "peer_host", fields = { identifier = 777, hitpoints = 100, constitution = 0 } },
		{ go_id = 30, kind = 1, go_type = "entity_enemy", owner_peer = "peer_host", fields = { unit_path = 5, hitpoints = 50, constitution = 0, position = { _nt = "v3", x = 1, y = 2, z = 0 } } },
		{ go_id = 31, kind = 3, go_type = "entity_weapon", owner_peer = "peer_host", fields = { unit_path = 9, parent_go_id = 30 } },
	}, { cam = { 1, 2, 20 } })

	-- t=2000: 敌人移动+迁移、状态 RPC、一次性 RPC、屏蔽类 RPC
	emit_frame(2000, 120)
	emit_update(30, { { "position", { _nt = "v3", x = 10, y = 20, z = 0 } } })
	emit_migrate(30, "peer_client", "peer_host")
	emit_rpc("peer_host", "rpc_stratagem_info", { 10, 1, 12, 3, 5 })
	emit_rpc("peer_host", "rpc_enemy_shoot_single", { 30, { _nt = "v3", x = 10, y = 20, z = 1 }, { _nt = "v3", x = 1, y = 0, z = 0 } })
	emit_rpc("peer_client", "rpc_set_hitpoints_request", { 30, 10, 10, 10 })
	emit_rpc("peer_client", "rpc_on_standing_change", { "peer_host", true, "a", "b" })

	-- t=4000~4500: 瞬态抛射物 go_id=40 生灭
	emit_frame(4000, 240)
	emit_create(40, 1, "entity_projectile", "peer_host", { unit_path = 99 })
	emit_frame(4500, 270)
	emit_destroy(40, "peer_host")

	-- t=5000: 虫巢(20, id=777)炸毁、关卡(id=888)删除、敌人(30)+武器(31)死并销毁
	emit_frame(5000, 300)
	emit_update(20, { { "hitpoints", 0 } })
	emit_rpc("peer_host", "rpc_sync_deleted_level_entity", { 888 })
	emit_update(30, { { "hitpoints", 0 } })
	emit_destroy(31, "peer_host")
	emit_destroy(30, "peer_host")

	-- t=10000: KF#1 含完整 Section 2
	emit_frame(10000, 600)
	emit_kf(1, 10000, 600, {
		{ go_id = 10, kind = 0, go_type = "player_mission", owner_peer = "peer_host", fields = { index = 1, xp = 50000, avatar_unit = 65535 } },
		{ go_id = 20, kind = 2, go_type = "level_entity_destroy_objective", owner_peer = "peer_host", fields = { identifier = 777, hitpoints = 0, constitution = 0 } },
	}, {
		dl = { 888 },
		fh = { 2 },
		strat = { { 10, 1, 12, 3, 2.4 } },
		gren = { { 10, "grenade_frag" } },
		mstate = { { 20, 1 } },
		anim = { { 10, { 1, 0, 2 } } },
		extract = { { 20, 45.2, 90.0 } },
		fortify = { { 20, 2, 15000, 0, 30.0 } },
		patrol = { { 5.0, 6.0, 4 }, { -3.0, 8.0, 2 } },
		pg_time = 10.2,
		respawn = { 3.0, 4.0, 0.0 },
		cam = { 5.0, 6.0, 20.0 },
	})

	-- t=12000: 新敌人(50) + 护盾墙 + 任务完成
	emit_frame(12000, 720)
	emit_create(50, 1, "entity_enemy", "peer_host", { unit_path = 6, hitpoints = 80, constitution = 0 })
	emit_rpc("peer_host", "rpc_shield_wall_create", { 50, { _nt = "v3", x = 1, y = 1, z = 0 }, { _nt = "v3", x = 0, y = 1, z = 0 }, 100 })
	emit_rpc("peer_host", "rpc_on_mission_done", { true })

	local body_only = tconcat(chunks)

	-- Footer + NEND
	local footer_off = cur_len
	local fp = {
		enc_u32le(720), enc_u32le(12000), enc_u64le(footer_off),
		enc_u32le(#dict_list), enc_u32le(6), enc_u32le(6), enc_u32le(3),
		enc_u32le(3), enc_u32le(1), enc_u32le(7), enc_u32le(#kfs), enc_u32le(0),
		enc_u32le(720), enc_f64le(12.0), enc_f32le(0.02), enc_f32le(0.1), enc_u32le(1),
		enc_raw_str("on_exit"),
		enc_u8(1), enc_u8(1), enc_u8(2), enc_u32le(50000), enc_raw_str("peer_host"), enc_raw_str("HostHero"), enc_raw_str("win32"),
		enc_u32le(#kfs),
	}
	for i = 1, #kfs do
		fp[#fp + 1] = enc_u32le(kfs[i].kidx) .. enc_u32le(kfs[i].t_ms) .. enc_u32le(kfs[i].frame) .. enc_u64le(kfs[i].off)
	end
	fp[#fp + 1] = enc_u32le(#dict_list)
	for i = 1, #dict_list do fp[#fp + 1] = enc_raw_str(dict_list[i]) end
	emit_rec(Core.REC.FOOTER, tconcat(fp))
	push(enc_u64le(footer_off) .. enc_u16le(1) .. enc_u16le(0) .. "NEND")

	return tconcat(chunks), body_only
end

local full_bytes, body_only_bytes = build_synthetic_nrec()
local syn_nrec, syn_err = Core.NrecFile.from_string(full_bytes, "synthetic_full.nrec")
check(syn_nrec ~= nil, "合成 .nrec 打开失败: " .. tostring(syn_err))
check(syn_nrec.has_footer == true, "完整样本应命中 Footer")

-- 搭建 Mock 3D 世界，精确追踪创建顺序、隐藏/恢复、残骸恢复、瞬态零折腾与 RPC 分发
local world = {
	alive = {},
	create_log = {},
	destroy_log = {},
	rpc_log = {},
	hidden_levels = {},
	restored_levels = {},
	wrecked_levels = {},
	recovered_wrecks = {},
	dead_units = {},
	mission_done_events = {},
}

local syn_player = Core.ReplayPlayer.new(syn_nrec, {
	real_my_peer = "peer_host", -- 刻意撞房主 peer_id 测重映射
	adapter = {
		on_go_created = function(gid, owner, kind, gtype)
			world.alive[gid] = { kind = kind, gtype = gtype, owner = owner }
			world.create_log[#world.create_log + 1] = gid
		end,
		on_go_updated = function(gid, updates)
			for i = 1, #updates do
				if updates[i][1] == "hitpoints" and updates[i][2] <= 0 then
					if gid == 20 then world.wrecked_levels[777] = true end
					if gid == 30 then world.dead_units[30] = true end
				end
			end
		end,
		on_go_destroyed = function(gid)
			world.alive[gid] = nil
			world.destroy_log[#world.destroy_log + 1] = gid
		end,
		on_rpc = function(rname, sender, args, n)
			world.rpc_log[#world.rpc_log + 1] = { rname = rname, sender = sender, args = args, n = n }
			if rname == "rpc_sync_deleted_level_entity" then
				world.hidden_levels[args[1]] = true
			end
		end,
		on_sync_deleted_level = function(lid)
			world.hidden_levels[lid] = true
		end,
		on_restore_level = function(lid)
			if world.hidden_levels[lid] then
				world.hidden_levels[lid] = nil
				world.restored_levels[lid] = true
			end
		end,
		on_recover_wrecked_level = function(lid)
			world.wrecked_levels[lid] = nil
			world.recovered_wrecks[lid] = true
		end,
		is_unit_dead_for_revive = function(gid) return world.dead_units[gid] == true end,
		is_level_wrecked = function(lid) return world.wrecked_levels[lid] == true end,
		on_mission_done = function(completed)
			world.mission_done_events[#world.mission_done_events + 1] = completed
		end,
	},
})

-- 4a) 顺序播放到 13s（覆盖全流程）
for _ = 1, 200 do
	syn_player:step(0.08)
end
check(syn_player.ended == true and syn_player.paused == true, "播到末尾应自动暂停并置 ended=true")
check(syn_player.mission_outcome == "COMPLETED", "任务结束标志应为 COMPLETED")
check(#world.mission_done_events == 1 and world.mission_done_events[1] == true, "on_mission_done 应被截获一次")
check(world.hidden_levels[888] == true, "关卡实体 888 应被藏不删隐藏")
check(world.wrecked_levels[777] == true, "虫巢 777 应被标记变残骸")
check(syn_player.vsession:game_object_owner(10) == "__replay_self__", "同账号自播 host peer 应重映射为 __replay_self__")

local saw_shoot, saw_blocked = false, false
for i = 1, #world.rpc_log do
	local rn = world.rpc_log[i].rname
	if rn == "rpc_enemy_shoot_single" then saw_shoot = true end
	if rn == "rpc_set_hitpoints_request" or rn == "rpc_on_standing_change" then saw_blocked = true end
end
check(saw_shoot == true, "正常播应分发一次性特效 RPC (rpc_enemy_shoot_single)")
check(saw_blocked == false, "屏蔽类 RPC 绝不能分发给 receiver")
print("[OK] 合成样本顺序播放通过（同账号防撞、C类拦截、B类正常播、任务完成截获、藏不删与残骸标记）")

-- 4b) 往回跳 13000 -> 2000：验证残骸恢复、隐藏恢复、敌人+附着武器按依赖序重建、oneshot不乱发
world.create_log = {}
world.destroy_log = {}
world.rpc_log = {}
syn_player:seek(2000)

check(world.hidden_levels[888] == nil and world.restored_levels[888] == true, "回拖后关卡 888 必须恢复显示")
check(world.recovered_wrecks[777] == true and world.wrecked_levels[777] == nil, "回拖后虫巢 777 必须触发残骸恢复")
check(world.alive[30] ~= nil and world.alive[31] ~= nil and world.alive[50] == nil, "回拖后 30/31 复活、50 消失")
check(syn_player.mission_outcome == nil, "回拖到任务结束前应清除 mission_outcome")
check(syn_player.vsession:game_object_owner(30) == "peer_client", "回拖后 GO_MIGRATE 新 owner 应准确恢复")

-- 检查依赖序：dynamic(30) 必须在 parented(31) 之前创建
local pos30, pos31 = nil, nil
for i = 1, #world.create_log do
	if world.create_log[i] == 30 then pos30 = i end
	if world.create_log[i] == 31 then pos31 = i end
end
check(pos30 ~= nil and pos31 ~= nil and pos30 < pos31, "重建依赖序必须满足 dynamic(30) 先于 parented(31)")

local seek_saw_shoot, seek_saw_strat = false, false
for i = 1, #world.rpc_log do
	if world.rpc_log[i].rname == "rpc_enemy_shoot_single" then seek_saw_shoot = true end
	if world.rpc_log[i].rname == "rpc_stratagem_info" then seek_saw_strat = true end
end
check(seek_saw_shoot == false, "Seek 快进区间不得分发一次性特效 RPC")
check(seek_saw_strat == true, "Seek 快进区间必须补发状态类 RPC (rpc_stratagem_info)")
print("[OK] 合成样本往回拖 (13s -> 2s) 通过（藏不删恢复、残骸恢复、依赖序重建、B类跳过、A类补发）")

-- 4c) 往前跳 2000 -> 10500：验证瞬态抛射物(40)零创建 + Section 2 全部 10 类状态正确补发
world.create_log = {}
world.rpc_log = {}
syn_player:seek(10500)

local created_transient = false
for i = 1, #world.create_log do
	if world.create_log[i] == 40 then created_transient = true end
end
check(created_transient == false, "快进跨过的瞬态抛射物 go_id=40 不得在 3D 世界白白创建")
check(world.hidden_levels[888] == true, "快进到 10.5s 后关卡 888 应重新隐藏")

local s2_seen = {}
for i = 1, #world.rpc_log do
	local r = world.rpc_log[i]
	s2_seen[r.rname] = r.args
end
check(s2_seen.rpc_sync_found_hidden_objectives ~= nil, "Section 2 缺 rpc_sync_found_hidden_objectives")
check(s2_seen.rpc_set_time_elapsed ~= nil and s2_seen.rpc_set_time_elapsed[1] == 10 and s2_seen.rpc_set_time_elapsed[2] == 0, "Section 2 rpc_set_time_elapsed 参数应为 (秒, 0)")
check(s2_seen.rpc_patrol_positions ~= nil and type(s2_seen.rpc_patrol_positions[1][1]) == "table", "Section 2 patrol_positions 应为 {{x,y},...} 二维数组")
check(s2_seen.rpc_stratagem_info ~= nil and s2_seen.rpc_grenade_info ~= nil, "Section 2 缺战备/手雷补发")
check(s2_seen.rpc_on_mission_state_changed ~= nil and s2_seen.rpc_animation_state ~= nil, "Section 2 缺任务状态/动画状态补发")
check(s2_seen.rpc_extraction_countdown ~= nil and s2_seen.rpc_update_objectve ~= nil and s2_seen.rpc_update_autodrop_time_left ~= nil, "Section 2 缺撤离/坚守补发")
check(s2_seen.rpc_on_spawn_position_info ~= nil, "Section 2 缺复活点补发")
print("[OK] 合成样本往前拖 (2s -> 10.5s) 通过（瞬态实体零折腾 + Section 2 全项格式精确补发）")

-- 4d) 崩溃残档（裁掉 Footer + NEND + 末尾 5 字节截断记录）降级扫描恢复验证
local truncated_bytes = string.sub(body_only_bytes, 1, #body_only_bytes - 5)
local trunc_nrec, trunc_err = Core.NrecFile.from_string(truncated_bytes, "truncated_crash.nrec")
check(trunc_nrec ~= nil, "崩溃残档打开失败: " .. tostring(trunc_err))
check(trunc_nrec.has_footer == false, "残档应走流式扫描分支 has_footer=false")
check(#trunc_nrec.kf_index == 2, "残档应扫描恢复 2 个关键帧，实际=" .. tostring(#trunc_nrec.kf_index))
check(trunc_nrec.duration_ms == 12000, "残档应恢复时长 12000ms，实际=" .. tostring(trunc_nrec.duration_ms))

local trunc_player = Core.ReplayPlayer.new(trunc_nrec, { real_my_peer = "peer_host" })
trunc_player:seek(10500)
assert_objects_equal(trunc_player.vsession.objects, syn_player.vsession.objects, "残档 Seek(10500) 应与完整档一致")
trunc_player:seek(2000)
syn_player:seek(2000)
assert_objects_equal(trunc_player.vsession.objects, syn_player.vsession.objects, "残档 Seek(2000) 应与完整档一致")
print("[OK] 崩溃截断残档（无 NEND/Footer 且末条残缺）流式恢复 + 前后 Seek 全部通过！")

-- =============================================================================
-- 校验 5：真录像 IntensityScanner（一次性 vs 分帧扫描等价性 + 统计/标记/耗时校验）
-- =============================================================================
section("校验 5：真录像战斗强度与关键时刻扫描（IntensityScanner）")

local function fmt_mmss(ms)
	local s = floor(math.max(0, ms or 0) / 1000)
	return sformat("%02d:%02d", floor(s / 60), s % 60)
end

local sc_full, sc_err = Core.IntensityScanner.open_file(SAMPLE_PATH)
check(sc_full ~= nil, "真录像打开强度扫描器失败: " .. tostring(sc_err))
sc_full:run_all()
check(sc_full.done == true, "一次性强度扫描结束后 done 应为 true")
check(sc_full.num_secs >= 1, "强度分桶秒数应 >= 1")
check(sc_full.elapsed_ms < 1000, "jit.off() 下真录像强度扫描应在 1000ms 内完成，实际=" .. tostring(sc_full.elapsed_ms))

-- 分帧切片扫描（每次 0.0005s 预算），断言结果与一次性扫描 100% 逐字段一致
local sc_chunk, sc_cerr = Core.IntensityScanner.open_file(SAMPLE_PATH)
check(sc_chunk ~= nil, "分帧强度扫描器打开失败: " .. tostring(sc_cerr))
local step_calls = 0
while not sc_chunk.done do
	sc_chunk:step(0.0005)
	step_calls = step_calls + 1
	check(step_calls < 50000, "分帧扫描器陷入死循环")
end
check(sc_chunk.num_secs == sc_full.num_secs, "分帧扫描秒数应与一次性扫描一致")
check(sc_chunk.total_kills == sc_full.total_kills, "分帧杀怪总数应与一次性扫描一致")
check(sc_chunk.total_stratagems == sc_full.total_stratagems, "分帧叫战备总数应与一次性扫描一致")
check(sc_chunk.total_fires == sc_full.total_fires, "分帧开火总数应与一次性扫描一致")
check(abs(sc_chunk.max_intensity - sc_full.max_intensity) < 1e-6, "分帧峰值强度应一致")
for i = 1, sc_full.num_secs do
	local a, b = sc_full.bins[i], sc_chunk.bins[i]
	check(a.kills == b.kills and a.stratagems == b.stratagems and a.fires == b.fires and abs(a.intensity - b.intensity) < 1e-6,
		"第 " .. tostring(i - 1) .. " 秒分帧扫描强度与一次性扫描不一致")
end
check(#sc_chunk.markers == #sc_full.markers, "分帧关键时刻数量应与一次性扫描一致")
for i = 1, #sc_full.markers do
	local a, b = sc_full.markers[i], sc_chunk.markers[i]
	check(a.kind == b.kind and a.t_ms == b.t_ms and a.go_id == b.go_id, "关键时刻 #" .. i .. " 不一致")
end
for lid, tms in pairs(sc_full.level_first_change_ms) do
	check(sc_chunk.level_first_change_ms[lid] == tms, "关卡单向首变时间 lid=" .. tostring(lid) .. " 不一致")
end

-- 统计合理性断言（兼容任何真录像，并针对已知样本做细查）
local non_zero_secs = 0
local quiet_secs = 0
for i = 1, sc_full.num_secs do
	if sc_full.bins[i].intensity > 0 then
		non_zero_secs = non_zero_secs + 1
	else
		quiet_secs = quiet_secs + 1
	end
end
check(non_zero_secs > 0, "真录像应存在战斗强度非零的秒")
check(sc_full.max_intensity > 0, "真录像峰值强度应 > 0")
-- 确认 markers 按时间升序
for i = 2, #sc_full.markers do
	check(sc_full.markers[i].t_ms >= sc_full.markers[i - 1].t_ms, "关键时刻列表应按 t_ms 升序")
end

local lvl_change_cnt = 0
for _ in pairs(sc_full.level_first_change_ms) do lvl_change_cnt = lvl_change_cnt + 1 end
print(sformat(
	"[OK] 真录像强度扫描通过：用时=%.1fms (分帧=%d步) 记录=%d 时长=%ds | 杀怪=%d 战备=%d 开火=%d | 活跃秒=%d 平静秒=%d 峰值=%.2f@%ds | 关键时刻=%d 单向关卡=%d",
	sc_full.elapsed_ms, step_calls, sc_full.records_scanned, sc_full.num_secs,
	sc_full.total_kills, sc_full.total_stratagems, sc_full.total_fires,
	non_zero_secs, quiet_secs, sc_full.max_intensity, sc_full.peak_sec,
	#sc_full.markers, lvl_change_cnt
))

-- 若指定了 arg[4] 路径，把每秒强度与关键时刻完整写入文件（delivery/intensity.txt）
local function build_intensity_report(sc, sample_label)
	local lines = {}
	local function add(s) lines[#lines + 1] = s end
	add("======================================================================")
	add("  HellBox NetPlay 战斗强度与关键时刻扫描报告")
	add("======================================================================")
	add("录像文件: " .. tostring(sample_label))
	add(sformat("录像时长: %s (%dms, 共 %d 秒分桶)", fmt_mmss(sc.duration_ms), sc.duration_ms, sc.num_secs))
	add(sformat("扫描统计: 记录=%d  用时=%.2fms (jit.off)  权重: 杀怪×%.1f + 战备×%.1f + 开火×%.1f",
		sc.records_scanned, sc.elapsed_ms,
		Core.CFG.INTENSITY_W_KILL, Core.CFG.INTENSITY_W_STRATAGEM, Core.CFG.INTENSITY_W_FIRE))
	add(sformat("总计事件: 杀怪=%d  叫战备=%d  开火=%d  峰值强度=%.2f (第 %d 秒 / %s)",
		sc.total_kills, sc.total_stratagems, sc.total_fires, sc.max_intensity, sc.peak_sec, fmt_mmss(sc.peak_sec * 1000)))
	add("")
	add("---- 关键时刻列表 (" .. tostring(#sc.markers) .. " 条) ----")
	local kind_cn = {
		death = "潜兵死亡 [红]",
		objective = "任务完成 [绿]",
		reinforce = "呼叫增援 [蓝]",
		extract = "撤离开始 [白]",
	}
	if #sc.markers == 0 then
		add("  (本录像无触发关键时刻)")
	else
		for i = 1, #sc.markers do
			local m = sc.markers[i]
			local extra = ""
			if m.detail and m.detail ~= "" then extra = extra .. " 详情=" .. tostring(m.detail) end
			if m.go_id then extra = extra .. " go_id=" .. tostring(m.go_id) end
			if m.level_id then extra = extra .. " level_id=" .. tostring(m.level_id) end
			if m.go_type then extra = extra .. " type=" .. tostring(m.go_type) end
			add(sformat("  #%d  %s (%6dms)  %-16s%s", i, fmt_mmss(m.t_ms), m.t_ms, kind_cn[m.kind] or m.kind, extra))
		end
	end
	add("")
	add("---- 关卡单向变化首次时刻 ----")
	local lids = {}
	for lid in pairs(sc.level_first_change_ms) do lids[#lids + 1] = lid end
	tsort(lids)
	if #lids == 0 then
		add("  (无)")
	else
		for i = 1, #lids do
			local lid = lids[i]
			local tms = sc.level_first_change_ms[lid]
			local meta = sc.level_meta[lid]
			add(sformat("  level_id=%-4d  首次单向变化=%s (%dms)  go_id=%s  type=%s",
				lid, fmt_mmss(tms), tms, tostring(meta and meta.go_id), tostring(meta and meta.go_type)))
		end
	end
	add("")
	add("---- 每秒战斗强度分布 ----")
	add(sformat("  %-5s  %-5s  %4s  %4s  %4s  %7s  %s", "秒", "时间", "杀怪", "战备", "开火", "强度", "波形"))
	local max_v = sc.max_intensity > 0 and sc.max_intensity or 1
	for i = 1, sc.num_secs do
		local b = sc.bins[i]
		local bar_n = 0
		if b.intensity > 0 then
			local lin = math.min(1, b.intensity / max_v)
			local shaped = 0.30 * lin + 0.70 * math.sqrt(lin)
			bar_n = math.max(1, floor(shaped * 32 + 0.5))
		end
		local bar = bar_n > 0 and string.rep("#", bar_n) or "."
		add(sformat("  %4ds  %s  %4d  %4d  %4d  %7.2f  |%s",
			b.sec, fmt_mmss(b.sec * 1000), b.kills, b.stratagems, b.fires, b.intensity, bar))
	end
	return tconcat(lines, "\n") .. "\n"
end

if INTENSITY_OUT_PATH and INTENSITY_OUT_PATH ~= "" then
	local report_txt = build_intensity_report(sc_full, SAMPLE_PATH)
	local wf, werr = io.open(INTENSITY_OUT_PATH, "wb")
	check(wf ~= nil, "写入 intensity 报告失败(" .. tostring(INTENSITY_OUT_PATH) .. "): " .. tostring(werr))
	wf:write(report_txt)
	wf:close()
	print("[OK] 已导出每秒强度与关键时刻报告至: " .. INTENSITY_OUT_PATH)
end

-- =============================================================================
-- 校验 6：需求 1（尸体同步+跳过死前动画）+ 需求 2（单向关卡按需换新）+ 全 4 类关键时刻
-- =============================================================================
section("校验 6：尸体同步、单向关卡按需恢复与 4 类关键时刻闭环")

local function build_ebar_synthetic_nrec()
	local chunks = {}
	local cur_len = 0
	local function push(s) chunks[#chunks + 1] = s; cur_len = cur_len + #s end
	local function emit_rec(rtype, payload)
		local off = cur_len
		push(enc_u8(rtype) .. enc_uvarint(#payload) .. payload)
		return off
	end

	local hbody = enc_u32le(1700001000)
		.. enc_f64le(1.0)
		.. enc_u16le(30)
		.. enc_u32le(10000)
		.. enc_u32le(654321)
		.. enc_u32le(0)
		.. enc_u16le(3)
		.. enc_u32le(100)
		.. enc_u8(4)
		.. enc_raw_str("planet_ebar")
		.. enc_raw_str("gid_ebar")
		.. enc_raw_str("peer_h")
		.. enc_raw_str("peer_h")
		.. enc_raw_str("rev1") .. enc_raw_str("gh1") .. enc_raw_str("eh1") .. enc_raw_str("win32")
		.. enc_u8(1)
		.. enc_u8(1) .. enc_u8(2) .. enc_u32le(10000) .. enc_raw_str("DiverAlpha") .. enc_raw_str("peer_h") .. enc_raw_str("win32")
	push("NREC" .. enc_u16le(1) .. enc_u16le(0) .. enc_u32le(#hbody) .. hbody)

	local dict_map, dict_list = {}, {}
	local function sid(str)
		if str == "" then return 0 end
		local id = dict_map[str]
		if not id then
			id = #dict_list + 1
			dict_list[id] = str
			dict_map[str] = id
			emit_rec(Core.REC.DICT_ADD, enc_uvarint(id) .. enc_raw_str(str))
		end
		return id
	end
	local function enc_val(v)
		if v == nil then return enc_u8(0x00)
		elseif v == false then return enc_u8(0x01)
		elseif v == true then return enc_u8(0x02)
		elseif type(v) == "number" then
			if floor(v) == v and v >= -2147483648 and v <= 2147483647 then
				return enc_u8(0x03) .. enc_svarint(v)
			end
			return enc_u8(0x05) .. enc_f32le(v)
		elseif type(v) == "string" then
			return enc_u8(0x07) .. enc_uvarint(sid(v))
		elseif type(v) == "table" and v._nt == "v3" then
			return enc_u8(0x08) .. enc_f32le(v.x) .. enc_f32le(v.y) .. enc_f32le(v.z)
		elseif type(v) == "table" then
			local parts = { enc_u8(0x0B), enc_uvarint(#v) }
			for i = 1, #v do parts[#parts + 1] = enc_val(v[i]) end
			return tconcat(parts)
		end
		error("unsupported val")
	end
	local function emit_frame(t_ms, frame)
		emit_rec(Core.REC.FRAME, enc_uvarint(t_ms) .. enc_uvarint(frame) .. enc_uvarint(16))
	end
	local function emit_create(gid, kind, gtype, owner, fields)
		local keys = {}
		for k in pairs(fields) do keys[#keys + 1] = k end
		tsort(keys)
		local gt_id, ow_id = sid(gtype), sid(owner)
		local k_ids, v_encs = {}, {}
		for i = 1, #keys do k_ids[i] = sid(keys[i]); v_encs[i] = enc_val(fields[keys[i]]) end
		local p = { enc_uvarint(gid), enc_u8(kind), enc_uvarint(gt_id), enc_uvarint(ow_id), enc_uvarint(#keys) }
		for i = 1, #keys do p[#p + 1] = enc_uvarint(k_ids[i]) .. v_encs[i] end
		emit_rec(Core.REC.GO_CREATE, tconcat(p))
	end
	local function emit_update(gid, kv)
		local k_ids, v_encs = {}, {}
		for i = 1, #kv do k_ids[i] = sid(kv[i][1]); v_encs[i] = enc_val(kv[i][2]) end
		local p = { enc_uvarint(gid), enc_u8(0), enc_uvarint(#kv) }
		for i = 1, #kv do p[#p + 1] = enc_uvarint(k_ids[i]) .. v_encs[i] end
		emit_rec(Core.REC.GO_UPDATE, tconcat(p))
	end
	local function emit_destroy(gid, peer)
		emit_rec(Core.REC.GO_DESTROY, enc_uvarint(gid) .. enc_uvarint(sid(peer)))
	end
	local function emit_rpc(sender, rname, args)
		local sp, rn = sid(sender), sid(rname)
		local a_encs = {}
		for i = 1, #args do a_encs[i] = enc_val(args[i]) end
		local p = { enc_u8(0), enc_u8(0), enc_uvarint(sp), enc_uvarint(rn), enc_uvarint(0), enc_uvarint(#args) }
		for i = 1, #args do p[#p + 1] = a_encs[i] end
		emit_rec(Core.REC.RPC, tconcat(p))
	end
	local kfs = {}
	local function emit_kf0(t_ms, frame, objs_arr, anim_arr)
		for i = 1, #objs_arr do
			local o = objs_arr[i]
			sid(o.go_type); sid(o.owner_peer)
			for k, v in pairs(o.fields) do sid(k); if type(v) == "string" then sid(v) end end
		end
		local p = { "KFRM", enc_uvarint(0), enc_uvarint(t_ms), enc_uvarint(frame), enc_uvarint(#objs_arr) }
		for i = 1, #objs_arr do
			local o = objs_arr[i]
			local ks = {}
			for k in pairs(o.fields) do ks[#ks + 1] = k end
			tsort(ks)
			p[#p + 1] = enc_uvarint(o.go_id) .. enc_u8(o.kind) .. enc_uvarint(sid(o.go_type)) .. enc_uvarint(sid(o.owner_peer)) .. enc_uvarint(#ks)
			for j = 1, #ks do p[#p + 1] = enc_uvarint(sid(ks[j])) .. enc_val(o.fields[ks[j]]) end
		end
		-- Section 2: 仅填充 anim_states
		p[#p + 1] = enc_uvarint(0) .. enc_uvarint(0) .. enc_uvarint(0) .. enc_uvarint(0) .. enc_uvarint(0)
		p[#p + 1] = enc_uvarint(#anim_arr)
		for i = 1, #anim_arr do p[#p + 1] = enc_uvarint(anim_arr[i][1]) .. enc_val(anim_arr[i][2]) end
		p[#p + 1] = enc_uvarint(0) .. enc_uvarint(0) .. enc_uvarint(0) .. enc_u8(0)
		local off = emit_rec(Core.REC.KEYFRAME, tconcat(p))
		kfs[#kfs + 1] = { kidx = 0, t_ms = t_ms, frame = frame, off = off }
	end

	-- t=0: player_mission(10), 敌怪(101, hp=30), 潜兵(102, hp=100), 发射平台(201, id=55), 未变关卡(202, id=56), 炸毁目标(203, id=57), 撤离信标(301)
	emit_frame(0, 1)
	local init_objs = {
		{ go_id = 10, kind = 0, go_type = "player_mission", owner_peer = "peer_h", fields = { name = "DiverAlpha", avatar_unit = 102 } },
		{ go_id = 101, kind = 1, go_type = "entity_enemy_health_navmesh_mover_status", owner_peer = "peer_h", fields = { unit_path = 1, hitpoints = 30 } },
		{ go_id = 102, kind = 1, go_type = "entity_character_avatar", owner_peer = "peer_h", fields = { unit_path = 2, hitpoints = 100 } },
		{ go_id = 201, kind = 2, go_type = "level_entity_objective_interact_object", owner_peer = "peer_h", fields = { identifier = 55, current_stage_index = 1, mission_state = 0 } },
		{ go_id = 202, kind = 2, go_type = "level_entity_objective_interact_object", owner_peer = "peer_h", fields = { identifier = 56, current_stage_index = 1, mission_state = 0 } },
		{ go_id = 203, kind = 2, go_type = "level_entity_objective_destroy_object", owner_peer = "peer_h", fields = { identifier = 57, hitpoints = 100, mission_state = 0 } },
		{ go_id = 301, kind = 1, go_type = "entity_extract_beacon", owner_peer = "peer_h", fields = { unit_path = 3, activated = false } },
	}
	for i = 1, #init_objs do
		local o = init_objs[i]
		emit_create(o.go_id, o.kind, o.go_type, o.owner_peer, o.fields)
	end
	-- KF#0 含死前 anim_states（go=101, go=102 都是活着的动画态）
	emit_kf0(0, 1, init_objs, { { 101, { 1, 2, 3 } }, { 102, { 4, 5, 6 } } })

	-- t=2000: 潜兵倒地(hp=-30 > -100，还没死)
	emit_frame(2000, 120)
	emit_update(102, { { "hitpoints", -30 } })

	-- t=3000: 敌怪(101)被击杀(hp=-50)，但尸体保留到 7000ms 才销毁
	emit_frame(3000, 180)
	emit_update(101, { { "hitpoints", -50 } })

	-- t=4000: 潜兵(102)彻底死亡(hp=-120 <= -100)，尸体保留到 9000ms 才销毁
	emit_frame(4000, 240)
	emit_update(102, { { "hitpoints", -120 } })

	-- t=5000: 发射平台(201, id=55)单向升级 stage 1->2 + 叫增援(stratagem_id=1) + 撤离点先变 shuttle_state=1（仅投信标，不得误报撤离开始）
	emit_frame(5000, 300)
	emit_update(201, { { "current_stage_index", 2 } })
	emit_rpc("peer_h", "rpc_activate_stratagem", { { _nt = "v3", x = 0, y = 0, z = 0 }, 1, 0, 102 })
	emit_create(302, 2, "level_entity_objective_extract_lz", "peer_h", { identifier = 58, shuttle_state = 0 })
	emit_update(302, { { "shuttle_state", 1 } })

	-- t=6000: 炸毁目标(203, id=57)被炸毁(hp=0)
	emit_frame(6000, 360)
	emit_update(203, { { "hitpoints", 0 } })

	-- t=7000: 敌怪(101)尸体腐烂销毁；撤离信标(301)激活开始撤离
	emit_frame(7000, 420)
	emit_destroy(101, "peer_h")
	emit_update(301, { { "activated", true } })

	-- t=8000: 发射平台(201, id=55)完成（同时发 RPC 和 GO_UPDATE，测标记去重！）
	emit_frame(8000, 480)
	emit_rpc("peer_h", "rpc_on_mission_state_changed", { 201, 1 })
	emit_update(201, { { "mission_state", 1 }, { "current_stage_index", 3 } })

	-- t=9000: 潜兵(102)销毁；结束帧 t=10000
	emit_frame(9000, 540)
	emit_destroy(102, "peer_h")
	emit_frame(10000, 600)

	local footer_off = cur_len
	local fp = {
		enc_u32le(600), enc_u32le(10000), enc_u64le(footer_off),
		enc_u32le(#dict_list), enc_u32le(10), enc_u32le(7), enc_u32le(7),
		enc_u32le(2), enc_u32le(0), enc_u32le(2), enc_u32le(#kfs), enc_u32le(0),
		enc_u32le(600), enc_f64le(10.0), enc_f32le(0.01), enc_f32le(0.05), enc_u32le(1),
		enc_raw_str("on_exit"),
		enc_u8(1), enc_u8(1), enc_u8(2), enc_u32le(10000), enc_raw_str("peer_h"), enc_raw_str("DiverAlpha"), enc_raw_str("win32"),
		enc_u32le(#kfs),
	}
	for i = 1, #kfs do
		fp[#fp + 1] = enc_u32le(kfs[i].kidx) .. enc_u32le(kfs[i].t_ms) .. enc_u32le(kfs[i].frame) .. enc_u64le(kfs[i].off)
	end
	fp[#fp + 1] = enc_u32le(#dict_list)
	for i = 1, #dict_list do fp[#fp + 1] = enc_raw_str(dict_list[i]) end
	emit_rec(Core.REC.FOOTER, tconcat(fp))
	push(enc_u64le(footer_off) .. enc_u16le(1) .. enc_u16le(0) .. "NEND")
	return tconcat(chunks)
end

local ebar_bytes = build_ebar_synthetic_nrec()
local ebar_nrec, ebar_err = Core.NrecFile.from_string(ebar_bytes, "ebar_synthetic.nrec")
check(ebar_nrec ~= nil, "E-bar 合成录像打开失败: " .. tostring(ebar_err))

-- 6a) 扫描 4 类关键时刻 + 关卡首次变化时间
local esc = Core.IntensityScanner.from_nrec(ebar_nrec)
esc:run_all()
check(esc.total_kills == 1, "敌怪击杀应恰好 1 次（按 hp<=0 计，不按销毁计），实际=" .. tostring(esc.total_kills))
check(esc.bins[4].kills == 1 and esc.bins[8].kills == 0, "杀怪应记在第 3s 桶（索引 4），不得记在 7s 销毁桶")
check(esc.total_stratagems == 1, "叫战备应为 1 次")
check(esc.level_first_change_ms[55] == 5000, "发射平台(55)首次单向变化应在 5000ms，实际=" .. tostring(esc.level_first_change_ms[55]))
check(esc.level_first_change_ms[56] == nil, "未变关卡(56)不应有首次变化时间")
check(esc.level_first_change_ms[57] == 6000, "炸毁目标(57)首次单向变化应在 6000ms，实际=" .. tostring(esc.level_first_change_ms[57]))

-- 4 类关键时刻全命中且去重（共 4 条：death@4000, reinforce@5000, extract@7000, objective@8000）
check(#esc.markers == 4, "4 类关键时刻应恰好 4 条（任务完成已去重），实际=" .. tostring(#esc.markers))
check(esc.markers[1].kind == "death" and esc.markers[1].t_ms == 4000 and esc.markers[1].detail == "DiverAlpha",
	"标记 #1 应为 4000ms 潜兵死亡且含玩家名 DiverAlpha")
check(esc.markers[2].kind == "reinforce" and esc.markers[2].t_ms == 5000,
	"标记 #2 应为 5000ms 呼叫增援")
check(esc.markers[3].kind == "extract" and esc.markers[3].t_ms == 7000,
	"标记 #3 应为 7000ms 开始撤离")
check(esc.markers[4].kind == "objective" and esc.markers[4].t_ms == 8000 and esc.markers[4].level_id == 55,
	"标记 #4 应为 8000ms 任务完成且去重带 level_id=55")
print("[OK] 4 类关键时刻标记（红/绿/蓝/白 + 玩家名 + 去重）与单向首变时间追踪全部通过！")

-- 6b) 需求 1 + 需求 2 Seek 闭环测试
local eb_world = {
	dirty_levels = {},
	recovered_log = {},
	dead_sync_log = {},
	anim_rpc_gids = {},
	obj_sync_calls = 0,
}
local eb_player = Core.ReplayPlayer.new(ebar_nrec, {
	real_my_peer = "other_peer",
	adapter = {
		on_level_dirty = function(lid) eb_world.dirty_levels[lid] = true end,
		is_level_dirty = function(lid) return eb_world.dirty_levels[lid] == true end,
		on_recover_level_unit = function(lid)
			eb_world.dirty_levels[lid] = nil
			eb_world.recovered_log[#eb_world.recovered_log + 1] = lid
		end,
		on_sync_dead_units = function(list)
			for i = 1, #list do
				eb_world.dead_sync_log[list[i].go_id] = list[i]
			end
		end,
		on_sync_objectives_after_seek = function()
			eb_world.obj_sync_calls = eb_world.obj_sync_calls + 1
		end,
		on_rpc = function(rname, _sender, args)
			if rname == "rpc_animation_state" and args[1] then
				eb_world.anim_rpc_gids[args[1]] = true
			end
		end,
	},
})
eb_player:set_level_first_changes(esc.level_first_change_ms)

-- 先顺播到末尾（55 与 57 都变脏，56 干净）
for _ = 1, 200 do eb_player:step(0.08) end
check(eb_world.dirty_levels[55] == true and eb_world.dirty_levels[57] == true and eb_world.dirty_levels[56] == nil,
	"顺播到末尾后 55/57 应变脏，56 保持干净")

-- 测 1：往回拖到 t=7000ms（>= 55 的 5000ms 且 >= 57 的 6000ms）-> 绝不白换！
eb_world.recovered_log = {}
eb_player:seek(7000)
check(#eb_world.recovered_log == 0, "回拖到 7000ms（晚于 55 和 57 首变时刻）不得白换任何关卡物件，实际=" .. tostring(#eb_world.recovered_log))

-- 测 2：往回拖到 t=5500ms（早于 57 的 6000ms，但晚于 55 的 5000ms）-> 只换 57，不换 55/56！
-- 同时 5500ms 时敌怪 101 已死未毁、潜兵 102 已死未毁 -> 验证尸体同步 & 跳过死前 rpc_animation_state！
eb_world.recovered_log = {}
eb_world.dead_sync_log = {}
eb_world.anim_rpc_gids = {}
eb_world.obj_sync_calls = 0
eb_player:seek(5500)
check(#eb_world.recovered_log == 1 and eb_world.recovered_log[1] == 57,
	"回拖到 5500ms 应只换新 57（不白换 55 和 56）")
check(eb_world.dead_sync_log[101] ~= nil and eb_world.dead_sync_log[102] ~= nil,
	"Seek 到 5500ms 时敌怪(101)与潜兵(102)均已死未毁，应全部进入 on_sync_dead_units")
check(eb_world.anim_rpc_gids[101] == nil and eb_world.anim_rpc_gids[102] == nil,
	"已死单位 101/102 绝不能补发死前关键帧的 rpc_animation_state")
check(eb_world.obj_sync_calls == 1, "Seek 结束后应触发 on_sync_objectives_after_seek 同步任务列表")

-- 测 3：往回拖到 t=2500ms（早于 55 的 5000ms；此时潜兵 102 仅倒地 hp=-30 > -100 未死，敌怪 101 活着）
eb_world.recovered_log = {}
eb_world.dead_sync_log = {}
eb_world.anim_rpc_gids = {}
eb_player:seek(2500)
check(#eb_world.recovered_log == 1 and eb_world.recovered_log[1] == 55,
	"回拖到 2500ms 应精准换新发射平台(55)，绝不白换 56")
check(eb_world.dead_sync_log[101] == nil and eb_world.dead_sync_log[102] == nil,
	"2500ms 潜兵仅倒地(hp=-30 > -100)不算已死，不得误切尸体")
check(eb_world.anim_rpc_gids[101] == true and eb_world.anim_rpc_gids[102] == true,
	"2500ms 活单位 101/102 应正常补发 rpc_animation_state")
print("[OK] 需求 1（尸体同步/潜兵倒地缓冲/跳过死前动画）与需求 2（单向关卡物件按需换新不白换）闭环全部通过！")

print(sformat("\n================ 全部校验通过：PASS=%d FAIL=%d ================", passed, failed))
