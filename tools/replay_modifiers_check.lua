-- tools/replay_modifiers_check.lua
-- 离线回归检查：验证回放对「更好的战备平衡」附带效果、状态栏小贴图与 200+ 修正参数录制/播放/Seek/还原的完整适配。
-- 运行方式：luajit tools/replay_modifiers_check.lua

local pass_cnt, fail_cnt = 0, 0

local function check(cond, msg)
	if cond then
		pass_cnt = pass_cnt + 1
	else
		fail_cnt = fail_cnt + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

-- ============================================================================
-- 1. 二进制打包工具（生成真实 .nrec v1 文件供 netplay 与 netrec_inspect 双重验证）
-- ============================================================================
local floor = math.floor
local char = string.char
local concat = table.concat

local function u8(v) return char(floor(v) % 256) end
local function u16(v)
	v = floor(v)
	return char(v % 256, floor(v / 256) % 256)
end
local function u32(v)
	v = floor(v)
	local b1 = v % 256; v = (v - b1) / 256
	local b2 = v % 256; v = (v - b2) / 256
	local b3 = v % 256; v = (v - b3) / 256
	return char(b1, b2, b3, v % 256)
end
local function u64(v)
	v = floor(v)
	local lo = v % 4294967296
	local hi = floor((v - lo) / 4294967296)
	return u32(lo) .. u32(hi)
end
local function uvarint(v)
	v = floor(v)
	if v < 128 then return char(v) end
	local t = {}
	while v >= 128 do
		t[#t + 1] = char((v % 128) + 128)
		v = floor(v / 128)
	end
	t[#t + 1] = char(v)
	return concat(t)
end
local function raw_str(s)
	s = tostring(s or "")
	return uvarint(#s) .. s
end
local function rec_chunk(rtype, payload)
	return u8(rtype) .. uvarint(#payload) .. payload
end

local function encode_hb_state(st)
	local parts = {}
	local flags = (st.bal_on and 1 or 0) + (st.blackout and 2 or 0)
	parts[#parts + 1] = u8(1) .. u8(flags) .. raw_str(st.tod or "") .. raw_str(st.weather or "") .. u8(#(st.perks or {}))
	for _, p in ipairs(st.perks or {}) do
		parts[#parts + 1] = u8(p.slot or 0) .. raw_str(p.peer_id or "") .. raw_str(p.perk or "")
			.. u8(p.pflags or 0) .. u16(p.val_a or 0) .. u16(p.val_b or 0)
	end
	parts[#parts + 1] = u8(#(st.hud or {}))
	for _, h in ipairs(st.hud or {}) do
		parts[#parts + 1] = raw_str(h.text or "") .. u8(h.a or 255) .. u8(h.r or 240) .. u8(h.g or 220) .. u8(h.b or 140)
	end
	if (st.vip_slot or 0) > 0 or (st.jugg_slot or 0) > 0 or (st.player_scales and #st.player_scales > 0) then
		parts[#parts + 1] = u8(st.vip_slot or 0) .. u8(st.jugg_slot or 0) .. u8(#(st.player_scales or {}))
		for _, ps in ipairs(st.player_scales or {}) do
			parts[#parts + 1] = u8(ps.slot) .. u16(ps.sc100)
		end
	end
	return concat(parts)
end

local function build_sample_nrec(path, ext_list, st1, st2)
	local hparts = {
		u32(1700000000),
		string.rep("\0", 8), -- base_game_time f64 = 0
		u16(30), u32(10000),
		u32(123456), u32(0), u16(1), u32(0),
		u8(4), -- is_server = true
		raw_str("planet_super_earth"), raw_str("g1"),
		raw_str("peer_host"), raw_str("peer_host"),
		raw_str("rev"), raw_str("gh"), raw_str("eh"), raw_str("win32"),
		u8(3),
		u8(1) .. u8(2) .. u32(100) .. raw_str("Host") .. raw_str("peer_host") .. raw_str("win32"),
		u8(2) .. u8(0) .. u32(200) .. raw_str("P2") .. raw_str("peer_p2") .. raw_str("win32"),
		u8(3) .. u8(0) .. u32(300) .. raw_str("P3") .. raw_str("peer_p3") .. raw_str("win32"),
		u8(#ext_list),
	}
	for _, kv in ipairs(ext_list) do
		hparts[#hparts + 1] = raw_str(kv[1]) .. raw_str(kv[2])
	end
	local hbody = concat(hparts)
	local header = "NREC" .. u16(1) .. u16(0) .. u32(#hbody) .. hbody

	local empty_kf0 = "KFRM" .. uvarint(0) .. uvarint(0) .. uvarint(1) .. uvarint(0)
		.. string.rep("\0", 10) -- 9 section2 zero counts + eflags=0
	local empty_kf1 = "KFRM" .. uvarint(1) .. uvarint(12000) .. uvarint(360) .. uvarint(0)
		.. string.rep("\0", 10)

	local body = {}
	local offset = #header
	local counts = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
	local kfs = {}

	local function push(rt, payload)
		local c = rec_chunk(rt, payload)
		if rt == 8 then
			kfs[#kfs + 1] = { idx = #kfs, t = (#kfs == 0) and 0 or 12000, frame = (#kfs == 0) and 1 or 360, off = offset }
		end
		if rt >= 1 and rt <= 9 then counts[rt] = counts[rt] + 1 end
		body[#body + 1] = c
		offset = offset + #c
	end

	push(2, uvarint(0) .. uvarint(1) .. uvarint(16))
	push(8, empty_kf0)
	push(10, encode_hb_state(st1))

	push(2, uvarint(12000) .. uvarint(360) .. uvarint(16))
	push(8, empty_kf1)
	push(10, encode_hb_state(st2))

	push(2, uvarint(15000) .. uvarint(450) .. uvarint(16))

	local fparts = {
		u32(450), u32(15000), u64(offset),
	}
	for i = 1, 9 do fparts[#fparts + 1] = u32(counts[i]) end
	fparts[#fparts + 1] = u32(0) .. string.rep("\0", 8) .. string.rep("\0", 4) .. string.rep("\0", 4) .. u32(1) .. raw_str("on_exit") .. u8(0)
	fparts[#fparts + 1] = u32(#kfs)
	for _, k in ipairs(kfs) do
		fparts[#fparts + 1] = u32(k.idx) .. u32(k.t) .. u32(k.frame) .. u64(k.off)
	end
	fparts[#fparts + 1] = u32(0) -- dict count
	local footer_chunk = rec_chunk(255, concat(fparts))
	local trailer = u64(offset) .. u16(1) .. u16(0) .. "NEND"

	local f = assert(io.open(path, "wb"))
	f:write(header)
	f:write(concat(body))
	f:write(footer_chunk)
	f:write(trailer)
	f:close()
end

-- ============================================================================
-- 2. 搭最小引擎桩并加载 netplay（纯核心）、custom_modifiers、better_loadout_menu、better_perks、better_gear
-- ============================================================================
local function vec3(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
Vector3 = setmetatable({
	zero = function() return vec3(0, 0, 0) end,
	up = function() return vec3(0, 0, 1) end,
	forward = function() return vec3(0, 1, 0) end,
	distance = function(a, b)
		local dx, dy, dz = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), (a.z or 0) - (b.z or 0)
		return math.sqrt(dx * dx + dy * dy + dz * dz)
	end,
	normalize = function(v) return v end,
	length_xy_squared = function(v) return (v.x or 0) ^ 2 + (v.y or 0) ^ 2 end,
}, { __call = function(_, x, y, z) return vec3(x, y, z) end })
Vector2 = setmetatable({}, { __call = function(_, x, y) return { x = x or 0, y = y or 0 } end })
Vector3Aux = { unbox = function(v) return v end, box = function(v) return v end }
Vector2Aux = { unbox = function(v) return v end }
Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b, a, r, g, b } end
Quaternion = setmetatable({
	forward = function() return vec3(0, 1, 0) end,
	look = function() return {} end,
}, { __call = function() return {} end })
Application = {
	time_since_launch = function() return 100.0 end,
	can_get = function() return true end,
}

local unit_scales = {}
local unit_alive_map = {}
Unit = {
	alive = function(u) return u ~= nil and unit_alive_map[u] ~= false end,
	world_position = function(u) return vec3(0, 0, 0) end,
	world_rotation = function() return {} end,
	set_local_scale = function(u, _node, sc) unit_scales[u] = sc.x end,
	get_data = function() return "" end,
	set_unit_visibility = function() end,
	flow_event = function() end,
	set_flow_variable = function() end,
}

local unit_inv = {}
local unit_comps = {}
EntityAux = {
	has_component = function(u, c) return unit_comps[u] and unit_comps[u][c] == true or false end,
	state = function(u, c)
		if c == "inventory" then return unit_inv[u] end
		return nil
	end,
	state_master = function() return nil end,
	owned = function() return false end,
}

LoadoutSettings = {
	perks = {
		[1] = { name = "perk_cardio" },
	},
}

local drawn_texts = {}
local drawn_images = {}
local mock_gui = {
	current_font = "body",
	ui_scale = 1,
	set_current_font = function(self, f) self.current_font = f end,
	rect = function() end,
	image = function(_, name) drawn_images[#drawn_images + 1] = name end,
	text = function(_, txt) drawn_texts[#drawn_texts + 1] = txt end,
}
Hud = {
	draw_hud = function() end,
	draw_stratagem_cooldown_list = function() end,
	draw_map = function(self)
		return self.entity_manager and self.entity_manager:get_slave_entities("uav_drone")
	end,
}
HudSettings = { settings = { player_hud = { stratagem_cooldown_info = { spacing = 4 } } } }

local vp_shading = {}
local cam_particles = {}
CameraManager = {
	camera_particles = cam_particles,
	add_camera_particle = function(_, id, fx) cam_particles[id] = fx end,
	remove_camera_particle = function(_, id) cam_particles[id] = nil end,
}

-- 先加载 netplay.lua 的纯 Lua 核心（此时不设 WorldManager/Boot，导出 HellBoxNetPlayCore）
assert(loadfile("mod/src/netplay.lua"))()
local Core = assert(rawget(_G, "HellBoxNetPlayCore"), "HellBoxNetPlayCore missing")

-- 再加载 custom_modifiers.lua、better_loadout_menu.lua、better_perks.lua、better_gear.lua
local u_host = { id = "u_host" }
local u_p2 = { id = "u_p2" }
local u_p3 = { id = "u_p3" }
local u_enemy = { id = "u_enemy" }
unit_alive_map[u_host] = true
unit_alive_map[u_p2] = true
unit_alive_map[u_p3] = true
unit_alive_map[u_enemy] = true
unit_comps[u_host] = { character = true, inventory = true }
unit_comps[u_p2] = { character = true, inventory = true }
unit_comps[u_p3] = { character = true, inventory = true }
unit_inv[u_host] = { perk = 1 } -- 原版占位天赋，验证回放能读出真实新天赋
unit_inv[u_p2] = { perk = 1 }
unit_inv[u_p3] = { perk = 1 }

local function make_go(slot, peer, av)
	return {
		exists = function() return true end,
		has = function(_, k) return k == "index" or k == "avatar_unit" end,
		get = function(_, k)
			if k == "index" then return slot end
			if k == "avatar_unit" then return av end
		end,
		owner = function() return peer end,
		owned = function() return false end,
	}
end

local mock_state = {
	players = {
		{ player_go = make_go(1, "__replay_self__", u_host) },
		{ player_go = make_go(2, "peer_p2", u_p2) },
		{ player_go = make_go(3, "peer_p3", u_p3) },
	},
	generated_level = { shading_environment_setting = "day", time_of_day = "day", environment = { path = "env_snow/env_snow" } },
	world_proxy = {
		viewports = {
			{ set_shading_environment_setting = function(_, k, w) vp_shading[k] = w end },
		},
	},
	entity_manager = {
		get_slave_entities = function(_, cname)
			if cname == "enemy" then return { [u_enemy] = true } end
			if cname == "uav_drone" then return {} end
			return {}
		end,
	},
}

Boot = {
	state_machine = {
		get_current_state_name = function() return "game" end,
		get_current_state = function() return mock_state end,
	},
}
WorldManager = { update = function() end }

assert(loadfile("mod/src/custom_modifiers.lua"))()
assert(loadfile("mod/src/better_loadout_menu.lua"))()
assert(loadfile("mod/src/better_perks.lua"))()
assert(loadfile("mod/src/better_gear.lua"))()

local CM = assert(rawget(_G, "CustomModifiersMod"))
local BL = assert(rawget(_G, "BetterLoadout"))
local BP = assert(rawget(_G, "BetterPerks"))
local BG = assert(rawget(_G, "BetterGear"))

-- 触发一次 tick 安装所有延迟钩子（Hud.draw_stratagem_cooldown_list 等）
WorldManager:update(0.016)

-- ============================================================================
-- 3. 测试 CustomModifiersMod.export_replay_ext 与 parse_replay_ext
-- ============================================================================
CM.apply_mods("better_gear_balance=1;p_scale_on=1;p_scale=1.35;e_scale=1.2;weather=blizzard;tod=night;sample_reveal=1;k01_hp_mult=1.5;k17_scale_mult=1.25")
CM.apply_bindings("all_enemies:scale:1.5")
CM.apply_rules("timer:spawn_loot:1:0:100:30:always:0:self")
CM.apply_cards("更好的战备平衡 + 极寒巨人")

local exported = CM.export_replay_ext()
check(type(exported) == "table", "export_replay_ext returns table when active")
check(type(exported.hb_cmod_mods) == "string" and exported.hb_cmod_mods:find("better_gear_balance=1", 1, true) ~= nil, "exported mods contains better_gear_balance=1")
check(exported.hb_cmod_mods:find("k01_hp_mult=1.5", 1, true) ~= nil, "exported mods contains k01_hp_mult=1.5")
check(exported.hb_cmod_cards == "更好的战备平衡 + 极寒巨人", "exported cards_str matches")

-- ============================================================================
-- 4. 生成真实 .nrec 文件并用 NrecFile + ReplayPlayer 实测播放与前后 Seek
-- ============================================================================
local tmp_nrec = os.getenv("TEMP") and (os.getenv("TEMP") .. "/hb_replay_mods_check.nrec") or "hb_replay_mods_check.nrec"
local ext_list = {
	{ "hb_cmod_mods", exported.hb_cmod_mods },
	{ "hb_cmod_bind", exported.hb_cmod_bind },
	{ "hb_cmod_rules", exported.hb_cmod_rules },
	{ "hb_cmod_cards", exported.hb_cmod_cards },
	{ "hb_bl_split", "1" },
	{ "hb_bl_bal", "1" },
	{ "hb_bl_perks", "1:peer_host=perk_fortress_core;2:peer_p2=perk_mysterious;3:peer_p3=perk_scavenger" },
}

local st1 = {
	bal_on = true,
	blackout = false,
	tod = "night",
	weather = "blizzard",
	perks = {
		{ slot = 1, peer_id = "peer_host", perk = "perk_fortress_core", pflags = 2, val_a = 0, val_b = 0 }, -- in_zone=true
		{ slot = 2, peer_id = "peer_p2", perk = "perk_mysterious", pflags = 1, val_a = 0, val_b = 0 }, -- stealthed=true
		{ slot = 3, peer_id = "peer_p3", perk = "perk_scavenger", pflags = 0, val_a = 115, val_b = 0 }, -- 115%
	},
	hud = {
		{ text = "[VIP] Host  HP:100%", a = 255, r = 255, g = 220, b = 90 },
		{ text = "敌军进化 Lv.2", a = 255, r = 255, g = 175, b = 85 },
	},
}

local st2 = {
	bal_on = true,
	blackout = true,
	tod = "night",
	weather = "blizzard",
	perks = {
		{ slot = 1, peer_id = "peer_host", perk = "perk_fortress_core", pflags = 0, val_a = 0, val_b = 0 }, -- in_zone=false
		{ slot = 2, peer_id = "peer_p2", perk = "perk_mysterious", pflags = 4, val_a = 65, val_b = 0 }, -- cd=6.5, ambush
		{ slot = 3, peer_id = "peer_p3", perk = "perk_scavenger", pflags = 0, val_a = 145, val_b = 0 }, -- 145%
	},
	hud = {
		{ text = "[FLOOR IS LAVA] 3.2s - DIVE / JUMP!", a = 255, r = 255, g = 90, b = 60 },
		{ text = "手雷 x5", a = 255, r = 255, g = 210, b = 120 },
		{ text = "警告：行星陨石火雨来袭！", a = 255, r = 255, g = 110, b = 70 },
	},
}

build_sample_nrec(tmp_nrec, ext_list, st1, st2)

local nrec, nerr = Core.NrecFile.open(tmp_nrec)
check(nrec ~= nil, "NrecFile.open succeeded: " .. tostring(nerr))
check(nrec.header.ext.hb_bl_bal == "1", "header ext hb_bl_bal parsed")
check(nrec.header.ext.hb_bl_split == "1", "header ext hb_bl_split parsed")
check(nrec.header.ext.hb_cmod_cards == "更好的战备平衡 + 极寒巨人", "header ext hb_cmod_cards parsed")

local last_cb_state = nil
local player = Core.ReplayPlayer.new(nrec, {
	real_my_peer = "peer_host",
	adapter = {
		on_hb_state = function(s) last_cb_state = s end,
	},
})

-- 模拟回放运行状态（并清空本地 CustomModifiersMod.mods，确认回放完全不依赖本地设置！）
CM.apply_mods("reset")
CM.apply_bindings("reset")
CM.apply_rules("reset")
CM.apply_cards("")

local R = {
	active = true,
	hud_hidden = false,
	light_on = false,
	replay_cmod = CM.parse_replay_ext(nrec.header.ext),
	replay_bal = true,
	replay_split = true,
	replay_perks = Core.parse_replay_perks(nrec.header.ext.hb_bl_perks, player.map_peer),
	hb_state = nil,
}
rawset(_G, "HellBoxNetPlayState", R)

-- 验证：回放期间游戏逻辑被保护（is_off=true, BP.is_active=false, BG.is_active=false），而回放只读视图与视觉层开启
check(CM.param_on("better_gear_balance") == false, "CM.param_on stays false in replay (gameplay hooks protected)")
check(CM.replay_param_on("better_gear_balance") == true, "CM.replay_param_on reads better_gear_balance=true")
check(CM.replay_param("k01_hp_mult", 1.0) == 1.5, "CM.replay_param reads k01_hp_mult=1.5")
check(CM.replay_param_on("sample_reveal") == true, "CM.replay_param_on reads sample_reveal=true")
check(BL.is_balance_replay() == true, "BL.is_balance_replay is true")
check(BP.is_active() == false and BP.is_replay_visual_active() == true, "BP gameplay off, replay visuals on")
check(BG.is_active() == false and BG.is_replay_visual_active() == true, "BG gameplay off, replay visuals on")

-- 正常播放到 500ms -> 收到 HB_STATE #1
player:pump_until(500)
R.hb_state = last_cb_state
check(type(R.hb_state) == "table" and #R.hb_state.perks == 3 and #R.hb_state.hud == 2, "pump_until(500) received HB_STATE #1")
check(R.hb_state.perks[1].mapped_peer == "__replay_self__", "peer_host mapped to __replay_self__")

-- 验证回放真实天赋解析（跳过原版占位 perk_cardio）
check(BL.get_unit_perk(u_host, mock_state) == "perk_fortress_core", "u_host resolves perk_fortress_core in replay")
check(BL.get_unit_perk(u_p2, mock_state) == "perk_mysterious", "u_p2 resolves perk_mysterious in replay")
check(BL.get_unit_perk(u_p3, mock_state) == "perk_scavenger", "u_p3 resolves perk_scavenger in replay")

-- 验证回放 HUD 战备冷却栏旁 32x32 天赋小贴图（状态 1：阵地核心 +25，静默协议隐身中，拾荒者 115%）
local hud_inst = { hd_gui = mock_gui, entity_manager = mock_state.entity_manager }
local function draw_perk_hud_for(u)
	drawn_texts = {}
	drawn_images = {}
	Hud.draw_stratagem_cooldown_list(hud_inst, { _hb_avatar_unit = u }, 200, 0, { stratagems = {} }, {}, false, false)
	return drawn_texts, drawn_images
end

local t1, img1 = draw_perk_hud_for(u_host)
check(t1[1] == "+25" and img1[1] == "stratagem_turret", "t=500ms fortress core HUD shows +25")
local t2, img2 = draw_perk_hud_for(u_p2)
check(#t2 == 0 and img2[1] == "stratagem_artillery_smoke", "t=500ms mysterious HUD shows stealthed icon (no countdown)")
local t3, img3 = draw_perk_hud_for(u_p3)
check(t3[1] == "115%" and img3[1] == "stratagem_uav", "t=500ms scavenger HUD shows 115%")

-- 验证回放左侧状态栏行（中文 & 英文 & 隐藏）
local hud_zh = Core.build_replay_hud_lines(R, true)
check(type(hud_zh) == "table" and #hud_zh == 3, "zh replay HUD has summary + 2 recorded lines")
check(hud_zh[1][1]:find("更好的战备平衡", 1, true) ~= nil and hud_zh[1][1]:find("修正参数", 1, true) ~= nil, "zh summary contains Better Gear Balance & Modifiers")
check(hud_zh[2][1] == "[VIP] Host  HP:100%" and hud_zh[3][1] == "敌军进化 Lv.2", "zh replay HUD reproduces recorded lines")
local hud_en = Core.build_replay_hud_lines(R, false)
check(hud_en[1][1]:find("Better Gear Balance", 1, true) ~= nil, "en summary contains Better Gear Balance")

R.hud_hidden = true
check(Core.build_replay_hud_lines(R, true) == nil, "hud_hidden suppresses replay HUD lines")
R.hud_hidden = false

-- 推进到 13000ms -> 收到 HB_STATE #2
player:pump_until(13000)
R.hb_state = last_cb_state
check(type(R.hb_state) == "table" and #R.hb_state.hud == 3 and R.hb_state.blackout == true, "pump_until(13000) received HB_STATE #2")

local t1b = draw_perk_hud_for(u_host)
check(t1b[1] == "-25", "t=13000ms fortress core HUD switches to -25")
local t2b = draw_perk_hud_for(u_p2)
check(t2b[1] == "7", "t=13000ms mysterious HUD switches to countdown 7s")
local t3b = draw_perk_hud_for(u_p3)
check(t3b[1] == "145%", "t=13000ms scavenger HUD switches to 145%")

-- 验证向后 Seek（从 13s 拖回 200ms）-> 精确回退到 HB_STATE #1！
player:seek(200)
R.hb_state = last_cb_state
check(type(R.hb_state) == "table" and #R.hb_state.hud == 2 and R.hb_state.blackout == false, "seek(200) restores HB_STATE #1")
local t1_back = draw_perk_hud_for(u_host)
check(t1_back[1] == "+25", "seek(200) restores fortress core +25 immediately")

-- 验证向前 Seek（从 200ms 拖到 13500ms）-> 精确跳到 HB_STATE #2！
player:seek(13500)
R.hb_state = last_cb_state
check(type(R.hb_state) == "table" and #R.hb_state.hud == 3 and R.hb_state.hud[3].text == "警告：行星陨石火雨来袭！", "seek(13500) restores HB_STATE #2")

-- 验证纯视觉回放层（昼夜、天气、体型缩放、全图样本显形）及退出回放 100% 零残留还原
CM.tick(0.3)
check(vp_shading.night == 1.0, "replay visuals apply night shading")
check(cam_particles.hb_cmod_weather == "effects/generated/camera_snow_blowing_snow", "replay visuals apply blizzard particle")
check(math.abs((unit_scales[u_host] or 1) - 1.35) < 0.01, "replay visuals apply player scale 1.35")
check(math.abs((unit_scales[u_enemy] or 1) - 1.5) < 0.01, "replay visuals apply enemy scale 1.2 * 1.25 = 1.5")

-- 验证 VIP 回放体型缩放（1. 新录像 REC.HB_STATE player_scales/vip_slot 精确还原 + Seek 切换；2. 旧录像仅靠 hb_cmod_mods + HUD [VIP] 反推）
local tmp_vip_nrec = (os.getenv("TEMP") or os.getenv("TMP") or ".") .. "/hb_replay_vip_check.nrec"
build_sample_nrec(tmp_vip_nrec, {
	{ "hb_cmod_mods", "vip_mode=1;vip_scale=2.2;guard_scale=0.7" },
}, {
	bal_on = false,
	blackout = false,
	tod = "",
	weather = "",
	perks = {},
	hud = { { text = "[VIP] P2  HP:100%", a = 255, r = 255, g = 220, b = 90 } },
	vip_slot = 2,
	jugg_slot = 0,
	player_scales = { { slot = 1, sc100 = 70 }, { slot = 2, sc100 = 220 }, { slot = 3, sc100 = 70 } },
}, {
	bal_on = false,
	blackout = false,
	tod = "",
	weather = "",
	perks = {},
	hud = { { text = "[VIP] P3  HP:90%", a = 255, r = 255, g = 220, b = 90 } },
	vip_slot = 3,
	jugg_slot = 0,
	player_scales = { { slot = 1, sc100 = 70 }, { slot = 2, sc100 = 70 }, { slot = 3, sc100 = 220 } },
})
local nrec_vip, verr = Core.NrecFile.open(tmp_vip_nrec)
check(nrec_vip ~= nil, "open VIP sample nrec: " .. tostring(verr))
local vp_cb = nil
local vip_player = Core.ReplayPlayer.new(nrec_vip, {
	real_my_peer = "peer_host",
	adapter = {
		on_hb_state = function(rec) vp_cb = rec end,
	},
})
local prev_cmod = R.replay_cmod
local prev_hs = R.hb_state
R.replay_cmod = CM.parse_replay_ext(nrec_vip.header.ext)
vip_player:pump_until(500)
R.hb_state = vp_cb
check(type(R.hb_state) == "table" and R.hb_state.vip_slot == 2 and type(R.hb_state.player_scales) == "table" and math.abs((R.hb_state.player_scales[2] or 0) - 2.2) < 0.01, "REC_HB_STATE decodes vip_slot=2 & player_scales[2]=2.2")
CM._replay_scale_acc = 1.0
CM.tick(0.016)
check(math.abs((unit_scales[u_p2] or 1) - 2.2) < 0.02, "replay VIP P2 scaled to 2.2x, got " .. tostring(unit_scales[u_p2]))
check(math.abs((unit_scales[u_host] or 1) - 0.7) < 0.02, "replay Guard Host scaled to 0.7x, got " .. tostring(unit_scales[u_host]))
-- Seek 到 13500ms（VIP 转移给 P3）-> P2 还原为护卫 0.7x，P3 变大到 2.2x
vip_player:seek(13500)
R.hb_state = vp_cb
CM._replay_scale_acc = 1.0
CM.tick(0.016)
check(math.abs((unit_scales[u_p3] or 1) - 2.2) < 0.02 and math.abs((unit_scales[u_p2] or 1) - 0.7) < 0.02, "replay seek VIP transfer scales P3=2.2x and P2=0.7x")
-- 旧录像兼容：无 vip_slot/player_scales 字段，仅靠 HUD `[VIP] P2  HP:80%` + hb_cmod_mods 也能让 P2 变大
R.hb_state = { hud = { { text = "[VIP] P2  HP:80%", a = 255, r = 255, g = 220, b = 90 } } }
CM._replay_scale_acc = 1.0
CM.tick(0.016)
check(math.abs((unit_scales[u_p2] or 1) - 2.2) < 0.02 and math.abs((unit_scales[u_p3] or 1) - 0.7) < 0.02, "legacy replay without vip_slot/player_scales parses [VIP] HUD and scales P2=2.2x")
nrec_vip:close()
R.replay_cmod = prev_cmod
R.hb_state = prev_hs

local map_res = Hud.draw_map(hud_inst)
local has_synth_uav = false
for _, v in pairs(map_res or {}) do
	if type(v) == "table" and type(v.state) == "table" and v.state.reveal_research_samples == true then
		has_synth_uav = true
	end
end
check(has_synth_uav, "sample_reveal works in replay Hud.draw_map")

-- 退出回放 -> 零残留还原
R.active = false
R.replay_cmod = nil
R.replay_bal = false
R.hb_state = nil
CM.tick(0.016)
check(math.abs((unit_scales[u_host] or 0) - 1.0) < 0.01, "exit replay restores player scale to 1.0")
check(math.abs((unit_scales[u_enemy] or 0) - 1.0) < 0.01, "exit replay restores enemy scale to 1.0")
check(cam_particles.hb_cmod_weather == nil, "exit replay removes replay weather particle")
check(CM.replay_param_on("better_gear_balance") == false, "exit replay clears replay_param_on")
check(Core.build_replay_hud_lines(R, true) == nil, "exit replay clears replay HUD lines")

nrec:close()

print(string.format("REPLAY_MODIFIERS_CHECK: PASS=%d FAIL=%d TMP=%s", pass_cnt, fail_cnt, tmp_nrec))
if fail_cnt > 0 then
	os.exit(1)
end
