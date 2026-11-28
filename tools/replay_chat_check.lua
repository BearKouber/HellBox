-- =============================================================================
-- 回放消息记录离线校验（直接 dofile 真正的 mod/src/netplay.lua，使用 HellBoxNetPlayCore）
-- 校验项：
--   1. 房主录像 20261128_201542_12122115.nrec（7 条聊天）与客机录像 20261128_140654_1862102104.nrec：
--      - IntensityScanner 一次性扫 & 分帧扫收集到的全部聊天（时间、槽位、名字、内容）
--      - 与 ReplayPlayer 顺序播放分发给假 adapter.on_rpc 的 rpc_text_chat 逐条核对一致
--   2. 合成客机录像（同时含 dir=0/TMODE.TO 与 dir=1/RECEIVED 聊天）：
--      - 验证 IntensityScanner 与 ReplayPlayer 共用 CoreUtil.should_accept_client_rpc，过滤完全一致
--   3. CoreUtil.chat_upto(msgs, target_ms, max) 边界与上限校验：
--      - 0ms 空、116912ms 恰好 1 条、末尾全部 7 条（新在前）、从末尾回拖 30s 只剩 30s 前
--      - 造 135 条假数据校验超过 100 条只保留最新 100 条
-- 用法：luajit.exe tools/replay_chat_check.lua [mod/src/netplay.lua] [host_nrec] [client_nrec]
-- =============================================================================

if jit and jit.off then
	jit.off()
end

local floor = math.floor
local schar = string.char
local sformat = string.format
local tconcat = table.concat

local NETPLAY_PATH = arg[1] or "mod/src/netplay.lua"
local REC_DIR = "C:/Users/Aurora/AppData/Roaming/Arrowhead/Helldivers/hellbox/netrec/"
local HOST_NREC = arg[2] or (REC_DIR .. "20261128_201542_12122115.nrec")
local CLIENT_NREC = arg[3] or (REC_DIR .. "20261128_140654_1862102104.nrec")

local pass_cnt, fail_cnt = 0, 0
local function check(cond, msg)
	if cond then
		pass_cnt = pass_cnt + 1
	else
		fail_cnt = fail_cnt + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

print("======================================================================")
print("  回放消息记录离线校验（replay_chat_check.lua）")
print("======================================================================")

_G._HELLBOX_NETPLAY_LOADED = nil
dofile(NETPLAY_PATH)
local Core = assert(_G.HellBoxNetPlayCore, "加载 HellBoxNetPlayCore 失败")
local CoreUtil = assert(Core.CoreUtil, "缺少 Core.CoreUtil")

check(type(CoreUtil.should_accept_client_rpc) == "function", "应导出 CoreUtil.should_accept_client_rpc")
check(type(CoreUtil.chat_upto) == "function", "应导出 CoreUtil.chat_upto")
check(Core.CFG.CHAT_HISTORY_MAX == 100, "CHAT_HISTORY_MAX 应为 100")

-- 工具：对一份真实 .nrec 同时跑 IntensityScanner（一次扫 + 分帧扫）与 ReplayPlayer 顺序播放
local function verify_nrec_chat(path, label, expected_min)
	print(sformat("\n[%s] %s", label, path))
	local nf, err = Core.NrecFile.open(path)
	check(nf ~= nil, label .. " 打开失败: " .. tostring(err))
	if not nf then return nil end

	print(sformat("  is_server=%s dur=%dms roster=%d",
		tostring(nf.header.is_server), nf.duration_ms or 0, #(nf.roster or {})))

	-- 1) IntensityScanner 一次性扫描
	local sc_full, serr = Core.IntensityScanner.from_nrec(nf)
	check(sc_full ~= nil, label .. " 创建扫描器失败: " .. tostring(serr))
	sc_full:run_all()
	check(sc_full.done == true, label .. " 一次性扫描应完成")

	-- 2) IntensityScanner 分帧扫描（验证分帧结果与一次性完全一致）
	local sc_step = assert(Core.IntensityScanner.from_nrec(nf))
	local guard = 0
	while not sc_step.done do
		sc_step:step(0.001)
		guard = guard + 1
		if guard > 100000 then break end
	end
	check(sc_step.done == true, label .. " 分帧扫描应完成")
	check(#sc_step.chat_msgs == #sc_full.chat_msgs, label .. " 分帧与一次性聊天条数应一致")

	-- 3) ReplayPlayer 顺序播放 + 假 adapter.on_rpc 统计实际发给游戏的 rpc_text_chat
	local live_chats = {}
	local player = nil
	player = Core.ReplayPlayer.new(nf, {
		real_my_peer = nf.header.host_peer_id ~= "" and nf.header.host_peer_id or "self_peer",
		adapter = {
			on_rpc = function(rname, sender, args, _n)
				if rname == "rpc_text_chat" then
					live_chats[#live_chats + 1] = {
						t_ms = player.stream_t_ms,
						slot = args[1],
						text = args[2],
						sender = sender,
					}
				end
			end,
		},
	})
	-- 推进直到录像末尾
	local pump_guard = 0
	while not player.ended do
		player.time_ms = (nf.duration_ms or 0) + 10000
		player:pump_until(player.time_ms)
		pump_guard = pump_guard + 1
		if pump_guard > 20000 then break end
	end
	check(player.ended == true, label .. " 顺序播放应正常到达末尾")

	local sc_msgs = sc_full.chat_msgs
	print(sformat("  扫描器收集=%d 条 | 顺序播放实际分发=%d 条", #sc_msgs, #live_chats))
	for i = 1, #sc_msgs do
		local m = sc_msgs[i]
		print(sformat("    #%d: t=%dms (%.1fs) slot=%s name=%q text=%q",
			i, m.t_ms, m.t_ms / 1000, tostring(m.slot), tostring(m.name), tostring(m.text)))
	end

	check(#sc_msgs == #live_chats, sformat("%s 扫描收集条数(%d) 应等于顺序播放实际分发条数(%d)", label, #sc_msgs, #live_chats))
	if expected_min then
		check(#sc_msgs == expected_min, sformat("%s 聊天条数应为 %d，实际=%d", label, expected_min, #sc_msgs))
	end
	for i = 1, math.min(#sc_msgs, #live_chats) do
		local a, b = sc_msgs[i], live_chats[i]
		check(a.t_ms == b.t_ms and a.slot == b.slot and a.text == b.text,
			sformat("%s 第 %d 条聊天不匹配: scan=(%d,%s,%q) live=(%d,%s,%q)",
				label, i, a.t_ms, tostring(a.slot), tostring(a.text), b.t_ms, tostring(b.slot), tostring(b.text)))
		local c = sc_step.chat_msgs[i]
		check(c and c.t_ms == a.t_ms and c.slot == a.slot and c.text == a.text and c.name == a.name,
			sformat("%s 分帧扫描第 %d 条聊天与一次性扫描不一致", label, i))
	end

	player:close()
	return sc_msgs, nf.duration_ms or 0
end

-- -----------------------------------------------------------------------------
-- 1. 真实房主录像（7 条聊天）与真实客机录像
-- -----------------------------------------------------------------------------
local host_msgs, host_dur = verify_nrec_chat(HOST_NREC, "1. 房主录像", 7)
verify_nrec_chat(CLIENT_NREC, "2. 客机录像", 0)

-- -----------------------------------------------------------------------------
-- 2. 合成客机录像：含应丢弃的 dir=0/TMODE.TO 聊天 & 应保留的 dir=1 聊天，验证两边一致
-- -----------------------------------------------------------------------------
print("\n[3. 合成客机录像 RPC 过滤一致性]")
do
	local function enc_u8(v) return schar(v % 256) end
	local function enc_u16le(v) return schar(v % 256, floor(v / 256) % 256) end
	local function enc_u32le(v)
		local b1 = v % 256; v = floor(v / 256)
		local b2 = v % 256; v = floor(v / 256)
		local b3 = v % 256; v = floor(v / 256)
		local b4 = v % 256
		return schar(b1, b2, b3, b4)
	end
	local function enc_uvarint(v)
		local out = {}
		while v >= 128 do out[#out + 1] = schar((v % 128) + 128); v = floor(v / 128) end
		out[#out + 1] = schar(v)
		return tconcat(out)
	end
	local function enc_svarint(v)
		if v >= 0 then return enc_uvarint(v * 2) end
		return enc_uvarint((-v * 2) - 1)
	end
	local function enc_raw_str(s) return enc_uvarint(#s) .. s end

	local chunks = {}
	local function push(s) chunks[#chunks + 1] = s end
	local function emit_rec(rtype, payload)
		push(enc_u8(rtype) .. enc_uvarint(#payload) .. payload)
	end

	-- is_server=false (flags bit 2 = 0)
	local hbody = enc_u32le(1700000000) .. ("\0"):rep(8) .. enc_u16le(30) .. enc_u32le(10000)
		.. enc_u32le(999) .. enc_u32le(0) .. enc_u16le(1) .. enc_u32le(0) .. enc_u8(0)
		.. enc_raw_str("planet_test") .. enc_raw_str("gid") .. enc_raw_str("peer_host") .. enc_raw_str("peer_client")
		.. enc_raw_str("r") .. enc_raw_str("g") .. enc_raw_str("e") .. enc_raw_str("win32")
		.. enc_u8(2)
		.. enc_u8(1) .. enc_u8(0) .. enc_u32le(100) .. enc_raw_str("HostA") .. enc_raw_str("peer_host") .. enc_raw_str("win32")
		.. enc_u8(2) .. enc_u8(2) .. enc_u32le(200) .. enc_raw_str("ClientB") .. enc_raw_str("peer_client") .. enc_raw_str("win32")
	push("NREC" .. enc_u16le(1) .. enc_u16le(0) .. enc_u32le(#hbody) .. hbody)

	local dmap, dlist = {}, {}
	local function sid(str)
		if str == "" then return 0 end
		local id = dmap[str]
		if not id then
			id = #dlist + 1
			dlist[id] = str
			dmap[str] = id
			emit_rec(Core.REC.DICT_ADD, enc_uvarint(id) .. enc_raw_str(str))
		end
		return id
	end
	local function emit_chat(t_ms, frame, dir, tmode, sender, slot, text)
		emit_rec(Core.REC.FRAME, enc_uvarint(t_ms) .. enc_uvarint(frame) .. enc_uvarint(16))
		local sp, rn, tx = sid(sender), sid("rpc_text_chat"), sid(text)
		local p = enc_u8(dir) .. enc_u8(tmode) .. enc_uvarint(sp) .. enc_uvarint(rn)
			.. enc_uvarint(0) .. enc_uvarint(2)
			.. enc_u8(0x03) .. enc_svarint(slot)
			.. enc_u8(0x07) .. enc_uvarint(tx)
		emit_rec(Core.REC.RPC, p)
	end

	-- 第 1 条：dir=0, TMODE.TO(3) -> 客机录像必须丢弃
	emit_chat(1000, 60, 0, Core.TMODE.TO, "peer_client", 2, "should_drop_to")
	-- 第 2 条：dir=1, TMODE.RECEIVED(5) -> 应保留
	emit_chat(2000, 120, 1, Core.TMODE.RECEIVED, "peer_host", 1, "keep_from_host")
	-- 第 3 条：dir=0, TMODE.ALL(0) -> 应保留
	emit_chat(3000, 180, 0, Core.TMODE.ALL, "peer_client", 2, "keep_from_client")

	local syn_nf, serr = Core.NrecFile.from_string(tconcat(chunks), "synthetic_client_chat.nrec")
	check(syn_nf ~= nil, "合成客机录像加载失败: " .. tostring(serr))
	local syn_sc = assert(Core.IntensityScanner.from_nrec(syn_nf))
	syn_sc:run_all()
	local syn_live = {}
	local syn_p
	syn_p = Core.ReplayPlayer.new(syn_nf, {
		real_my_peer = "viewer_peer",
		adapter = {
			on_rpc = function(rname, _sender, args)
				if rname == "rpc_text_chat" then
					syn_live[#syn_live + 1] = { t_ms = syn_p.stream_t_ms, slot = args[1], text = args[2] }
				end
			end,
		},
	})
	while not syn_p.ended do
		syn_p.time_ms = 10000
		syn_p:pump_until(10000)
	end
	check(#syn_sc.chat_msgs == 2 and #syn_live == 2,
		sformat("合成客机录像应过滤掉 dir=0/TO 仅留 2 条，实际 scan=%d live=%d", #syn_sc.chat_msgs, #syn_live))
	check(syn_sc.chat_msgs[1].text == "keep_from_host" and syn_sc.chat_msgs[1].name == "HostA", "合成客机第 1 条应为 HostA: keep_from_host")
	check(syn_sc.chat_msgs[2].text == "keep_from_client" and syn_sc.chat_msgs[2].name == "ClientB", "合成客机第 2 条应为 ClientB: keep_from_client")
	check(syn_live[1].text == syn_sc.chat_msgs[1].text and syn_live[2].text == syn_sc.chat_msgs[2].text, "合成客机顺序播放与扫描器逐条一致")
	print("  合成客机过滤验证通过（丢弃 dir=0/TMODE.TO，保留 2 条，两端一致）")
	syn_p:close()
end

-- -----------------------------------------------------------------------------
-- 3. CoreUtil.chat_upto(msgs, target_ms, max) 完整行为校验
-- -----------------------------------------------------------------------------
print("\n[4. CoreUtil.chat_upto 时间裁剪与 100 条上限校验]")
if host_msgs then
	-- 拖到 0 秒 -> 空
	local r0 = CoreUtil.chat_upto(host_msgs, 0, 100)
	check(#r0 == 0, "拖到 0ms 应为空，实际=" .. tostring(#r0))

	-- 拖到 116911ms -> 空（边界 -1ms）
	local r_pre = CoreUtil.chat_upto(host_msgs, 116911, 100)
	check(#r_pre == 0, "拖到 116911ms 应为空，实际=" .. tostring(#r_pre))

	-- 拖到 116912ms -> 正好 1 条（槽位 3 "救我"）
	local r1 = CoreUtil.chat_upto(host_msgs, 116912, 100)
	check(#r1 == 1, "拖到 116912ms 应正好 1 条，实际=" .. tostring(#r1))
	check(r1[1] and r1[1].slot == 3 and r1[1].text == "救我" and r1[1].name == "Six",
		sformat("116912ms 第 1 条应为 slot=3 name='Six' text='救我'，实际=(%s,%q,%q)",
			tostring(r1[1] and r1[1].slot), tostring(r1[1] and r1[1].name), tostring(r1[1] and r1[1].text)))

	-- 拖到最后 -> 全部 7 条，新的在前
	local r_end = CoreUtil.chat_upto(host_msgs, host_dur, 100)
	check(#r_end == 7, "拖到末尾应有 7 条，实际=" .. tostring(#r_end))
	check(r_end[1].t_ms == 514726 and r_end[1].text == "左边分屏", "末尾列表 [1] 应为最新一条 (514726ms)")
	check(r_end[7].t_ms == 116912 and r_end[7].text == "救我", "末尾列表 [7] 应为最早一条 (116912ms)")

	-- 先拖到最后再拖回 30 秒 (30000ms) -> 只剩 30 秒前的（0 条）；再测拖回 200000ms -> 前 2 条且新在前
	local r_back30 = CoreUtil.chat_upto(host_msgs, 30000, 100)
	check(#r_back30 == 0, "从末尾拖回 30s 应只剩 30s 前的（0 条），实际=" .. tostring(#r_back30))
	local r_back200 = CoreUtil.chat_upto(host_msgs, 200000, 100)
	check(#r_back200 == 2 and r_back200[1].t_ms == 191462 and r_back200[2].t_ms == 116912,
		"拖到 200s 应剩前 2 条且新在前")
	print("  真实录像 chat_upto (0ms / 116911ms / 116912ms / end / back 30s / back 200s) 全部通过")
end

-- 假数据：135 条聊天，验证超过 100 条只保留最新 100 条，以及往回拖到 30 秒只剩 30 秒前的
do
	local fake = {}
	for i = 1, 135 do
		fake[i] = { t_ms = i * 1000, slot = ((i - 1) % 8) + 1, name = "P" .. tostring(i), text = "msg_" .. tostring(i) }
	end
	local r_all = CoreUtil.chat_upto(fake, 200000, 100)
	check(#r_all == 100, "超过 100 条时应只保留最新 100 条，实际=" .. tostring(#r_all))
	check(r_all[1].t_ms == 135000 and r_all[1].text == "msg_135", "保留结果 [1] 应为最新第 135 条")
	check(r_all[100].t_ms == 36000 and r_all[100].text == "msg_36", "保留结果 [100] 应为第 36 条")

	-- 先到末尾再拖回 30 秒 (30000ms) -> 只剩 1..30s 共 30 条，新在前
	local r_30 = CoreUtil.chat_upto(fake, 30000, 100)
	check(#r_30 == 30, "假数据回拖到 30s 应只剩 30 条，实际=" .. tostring(#r_30))
	check(r_30[1].t_ms == 30000 and r_30[30].t_ms == 1000, "假数据回拖 30s 应满足新在前 (30s..1s)")
	print("  假数据 135 条上限裁剪(100) + 回拖 30s(30 条) 校验全部通过")
end

print(sformat("\n================ 结果：PASS=%d FAIL=%d ================", pass_cnt, fail_cnt))
if fail_cnt > 0 then
	os.exit(1)
end
