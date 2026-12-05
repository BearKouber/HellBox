-- 离线校验：HellBox 第 4 步「全部跟随房主 + 全部分屏 + 人质保护看房主 + 修正参数卡房间数据」
-- 用法：luajit.exe tools/follow_host_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

local function load_mod(rel, subs)
	local f = assert(io.open(rel, "rb"), "cannot open " .. rel)
	local src = f:read("*a")
	f:close()
	for k, v in pairs(subs or {}) do
		src = src:gsub(k, v)
	end
	local fn, err = loadstring(src, "@" .. rel)
	assert(fn, "compile error in " .. rel .. ": " .. tostring(err))
	fn()
end

-- 公共假环境（屏蔽真实 APPDATA，绝不读本机真实设置）
os.getenv = function() return nil end
local SIM_TIME = 10.0
Application = {
	time_since_launch = function() return SIM_TIME end,
}
WorldManager = { update = function() end }
HellBoxAlive = {
	_on = true,
	on = function() return HellBoxAlive._on end,
	off = function() return not HellBoxAlive._on end,
}
HellBoxNetPlayState = { active = false }
HellBoxOptions = {
	drop = false,
	drop_key = "z",
	drop_first = "backpack",
	supply = false,
	supply_key = "7",
	dh_hidden = false,
	eight_players = false,
}
HellBoxCarryOn = false

local LOBBY_STORE = {}
local MEMBER_STORE = {}
local MEMBER_WRITES = 0
SteamLobby = {
	set_data = function(lob, k, v)
		LOBBY_STORE[lob] = LOBBY_STORE[lob] or {}
		LOBBY_STORE[lob][k] = v
	end,
	data = function(lob, k)
		return LOBBY_STORE[lob] and LOBBY_STORE[lob][k] or ""
	end,
	set_member_data = function(lob, k, v)
		MEMBER_WRITES = MEMBER_WRITES + 1
		local me = Network.peer_id()
		MEMBER_STORE[lob] = MEMBER_STORE[lob] or {}
		MEMBER_STORE[lob][me] = MEMBER_STORE[lob][me] or {}
		MEMBER_STORE[lob][me][k] = v
	end,
	member_data = function(lob, peer, k)
		return MEMBER_STORE[lob] and MEMBER_STORE[lob][peer] and MEMBER_STORE[lob][peer][k] or ""
	end,
}
local function set_peer_member(lob, peer, k, v)
	MEMBER_STORE[lob] = MEMBER_STORE[lob] or {}
	MEMBER_STORE[lob][peer] = MEMBER_STORE[lob][peer] or {}
	MEMBER_STORE[lob][peer][k] = v
end

local function make_lobby(id, is_host, host_peer, extra_data_tbl)
	local lob = {
		lobby = id,
		backend_type = "STEAM",
		_valid = true,
		_host = is_host,
		_host_peer = host_peer or "host_peer_1",
		data_table = extra_data_tbl and extra_data_tbl.dt or {},
		data = extra_data_tbl and extra_data_tbl.d or {},
		is_valid = function(self) return self._valid end,
		is_host = function(self) return self._host end,
		lobby_host = function(self) return self._host_peer end,
		members = function() return {} end,
		update_room_values = function() end,
		set_data = function(self, k, v)
			local idx = self.data_table[k]
			if idx then self.data[idx] = v end
		end,
	}
	return lob
end

NetworkGlobal = { lobby = nil }
Network = { peer_id = function() return "me_peer_000001" end }
BUILD_ENGINE_HASH = "vanilla_hash_1234"
Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
}
EntityAux = {
	owner = function(u) return u._owner end,
	owned = function(u) return u._owned == true end,
	state = function(u, comp) return u._states and u._states[comp] end,
	has_component = function(u, comp) return u._comps and u._comps[comp] == true end,
	queue_command_master = function() end,
}
Boot = { state_machine = { current_state_name = "menu", state = {} } }

-- 预先放 NpcEscortComponent（模拟非游戏态已定义原版函数）
local escort_native_calls, escort_wrapped_calls = 0, 0
local function orig_escort_fn()
	escort_native_calls = escort_native_calls + 1
	return "native"
end
NpcEscortComponent = { update_derived_master = orig_escort_fn }

-- 1) 加载核心模块
load_mod("mod/src/hellbox_follow.lua")
load_mod("mod/src/hellbox_room_gate.lua")
load_mod("mod/src/hellbox_8p.lua", {
	['"@HELLBOX_8P@"'] = '"1"',
	['"@HELLBOX_8P_ONLY@"'] = '"1"',
})
-- 加载 hellbox_dh（测试 dh_hidden）
Level = {
	get_data = function(_lvl, key)
		if key == "objective_hidden_data" then return "HIDDEN_TABLE" end
		return nil
	end,
}
load_mod("mod/src/hellbox_dh.lua")
-- 触发 hellbox_dh 里的延迟挂钩（通过跑一帧 WorldManager.update）
WorldManager.update(WorldManager, 0.016)

-- 加载 carry_vehicle（需先准备假 CharacterStateCarry）
local carry_entered_disable_seen = false
CharacterStateCarry = {
	on_enter = function(unit, _ctx, _dt, _ctrl)
		EntityAux.queue_command_master(unit, "interactor", "set_enabled", false)
	end,
	update = function() end,
	on_exit = function() end,
}
CharacterStateIdle = { update = function() end }
CharacterStateWalk = { update = function() end }
CharacterStateSprint = { update = function() end }
CharacterStateAim = { update = function() end }
CharacterStateAimWalk = { update = function() end }
CharacterStateReload = { update = function() end }
local orig_qcm = EntityAux.queue_command_master
EntityAux.queue_command_master = function(u, comp, cmd, val)
	if comp == "interactor" and cmd == "set_enabled" and val == false then
		carry_entered_disable_seen = true
	end
	return orig_qcm(u, comp, cmd, val)
end
load_mod("mod/src/carry_vehicle.lua")

-- 加载 camera_link（此时 Boot 在 menu，应抓到 orig_escort_fn）
load_mod("mod/src/camera_link.lua")

-- 假 HellBoxPlay.own_split_on / split_on 辅助（测试完再测真 hellbox_play.lua）
local own_split = false
HellBoxPlay = {
	own_split_on = function() return own_split end,
	split_on = function()
		if HellBoxAlive.off() then return false end
		local v, fh = HellBoxFollow.get("split", own_split)
		if fh then return v == true end
		return own_split
	end,
}

-- ============================================================================
-- 测试 1：HellBoxFollow 编解码与房主广播
-- ============================================================================
local enc = HellBoxFollow.encode({
	carry = true, drop = false, supply = true, dh_hidden = true, eight_players = true, split = false,
})
check(enc == "HBF1|carry=1;drop=0;supply=1;dh_hidden=1;eight_players=1;split=0;hb_on=0", "encode format: " .. tostring(enc))
local dec = HellBoxFollow.decode(enc)
check(dec and dec.carry == true and dec.drop == false and dec.supply == true
	and dec.dh_hidden == true and dec.eight_players == true and dec.split == false and dec.hb_on == false, "decode roundtrip")

-- 房主开着全部 6 项广播（+ hb_on=1）
NetworkGlobal.lobby = make_lobby("LOB_1", true)
HellBoxCarryOn = true
HellBoxOptions.drop = true
HellBoxOptions.supply = true
HellBoxOptions.dh_hidden = true
HellBoxOptions.eight_players = true
own_split = true
SIM_TIME = 20
HellBoxFollow.refresh()
check(SteamLobby.data("LOB_1", "hellbox_follow") == "HBF1|carry=1;drop=1;supply=1;dh_hidden=1;eight_players=1;split=1;hb_on=1",
	"host publishes all 6 true + hb_on=1: " .. tostring(SteamLobby.data("LOB_1", "hellbox_follow")))

-- 房主关掉 HellBox -> 广播全 0（含 hb_on=0）
HellBoxAlive._on = false
SIM_TIME = 22
HellBoxFollow.refresh()
check(SteamLobby.data("LOB_1", "hellbox_follow") == "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=0",
	"host alive off publishes all 0 + hb_on=0: " .. tostring(SteamLobby.data("LOB_1", "hellbox_follow")))
HellBoxAlive._on = true

-- ============================================================================
-- 测试 2：客机跟随（房主开 & 客机本机全关 -> 客机全生效）
-- ============================================================================
SteamLobby.set_data("LOB_2", "hellbox_follow", "HBF1|carry=1;drop=1;supply=1;dh_hidden=1;eight_players=1;split=1")
NetworkGlobal.lobby = make_lobby("LOB_2", false, "host_A")
HellBoxCarryOn = false
HellBoxOptions.drop = false
HellBoxOptions.supply = false
HellBoxOptions.dh_hidden = false
HellBoxOptions.eight_players = false
own_split = false
SIM_TIME = 30
HellBoxFollow.refresh()

for _, k in ipairs({ "carry", "drop", "supply", "dh_hidden", "eight_players", "split" }) do
	local v, fh = HellBoxFollow.get(k, false)
	check(v == true and fh == true, "guest follows host ON for " .. k)
end

-- 验证 carry_vehicle：客机本机 HellBoxCarryOn=false，但房主开 -> on_enter 拦住 set_enabled(false)
carry_entered_disable_seen = false
CharacterStateCarry.on_enter({}, {}, 0, {})
check(carry_entered_disable_seen == false, "carry_vehicle enabled by host even when local is false")

-- 验证 hellbox_dh：客机本机 dh_hidden=false，但房主开 -> Level.get_data 返回 nil（显示隐藏目标）
check(Level.get_data({}, "objective_hidden_data") == nil, "dh_hidden enabled by host when local is false")

-- 验证 hellbox_8p：客机本机 eight_players=false，但房主开 -> effective() 为 true，且 engine_hash 带 |hb8|hb13
check(HellBox8P.effective() == true, "8p effective follows host ON")
WorldManager.update(WorldManager, 0.016)
check(BUILD_ENGINE_HASH:find("|hb8|hb13", 1, true) ~= nil, "client engine_hash keeps |hb8|hb13 when HellBox alive")

-- 验证 camera_link：房主 split=1 -> 客机 mask=7
local mask = HellBoxCameraLink.read_settings()
check(mask == 7, "camera_link follows host split=1 -> mask 7, got " .. tostring(mask))

-- ============================================================================
-- 测试 3：客机不能自己开（房主全关 & 客机本机全开 -> 客机全关）
-- ============================================================================
SteamLobby.set_data("LOB_2", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0")
HellBoxCarryOn = true
HellBoxOptions.drop = true
HellBoxOptions.supply = true
HellBoxOptions.dh_hidden = true
HellBoxOptions.eight_players = true
own_split = true
SIM_TIME = 35
HellBoxFollow.refresh()

for _, k in ipairs({ "carry", "drop", "supply", "dh_hidden", "eight_players", "split" }) do
	local v, fh = HellBoxFollow.get(k, true)
	check(v == false and fh == true, "guest blocked by host OFF for " .. k)
end

carry_entered_disable_seen = false
CharacterStateCarry.on_enter({}, {}, 0, {})
check(carry_entered_disable_seen == true, "carry_vehicle disabled by host even when local is true")
check(Level.get_data({}, "objective_hidden_data") == "HIDDEN_TABLE", "dh_hidden disabled by host when local is true")
check(HellBox8P.effective() == false, "8p effective follows host OFF")
check(HellBoxCameraLink.read_settings() == 0, "camera_link follows host split=0 -> mask 0")

-- 客机自己关掉 HellBox -> 就算房主全开，客机也必须全按原版
SteamLobby.set_data("LOB_2", "hellbox_follow", "HBF1|carry=1;drop=1;supply=1;dh_hidden=1;eight_players=1;split=1")
HellBoxAlive._on = false
SIM_TIME = 40
HellBoxFollow.refresh()
local v_off, fh_off = HellBoxFollow.get("carry", false)
check(v_off == false and fh_off == false, "guest HellBox off ignores host")
check(HellBox8P.effective() == false, "8p effective false when local HellBox off")
check(HellBoxCameraLink.read_settings() == 0, "camera_link 0 when local HellBox off")
HellBoxAlive._on = true

-- ============================================================================
-- 测试 4：房主只开了单独版 CameraCTRL（没装 HellBox），客机全部分屏跟随
-- ============================================================================
NetworkGlobal.lobby = make_lobby("LOB_STANDALONE", false, "host_cam_peer")
own_split = false
HellBoxOptions.eight_players = false
SIM_TIME = 50
HellBoxFollow.refresh()
check(HellBoxFollow.has_host() == false, "standalone host has no hellbox_follow")

local host_avatar = {
	_alive = true,
	_owner = "host_cam_peer",
	_states = { health = { is_dead = false } },
}
local cam_state = { active = false, is_reverse = true, look_ahead = 9 } -- phase 0, mode 3 (odd)
local fake_game = {
	players = {
		{ player_go = { exists = function() return true end, owned = function() return false end, get = function(_, k) return k == "avatar_unit" and host_avatar or nil end } },
	},
	entity_manager = {
		component_name_to_contexts = {
			camera_target = { slave = { [host_avatar] = { state = cam_state } } },
			health = { slave = { [host_avatar] = { state = { is_dead = false } } } },
		},
	},
}
Boot.state_machine = { current_state_name = "game", state = fake_game }

-- 第 0 步：刚看到 phase 0，steps=0 -> 还不算确认
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
check(HellBoxRoomGate.host_camera_mode() == 0, "standalone cam needs 2 phase advances")
-- 第 1 步：phase 1 (look_ahead = 11, mode=3)
SIM_TIME = 50.5
cam_state.look_ahead = 11
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
check(HellBoxRoomGate.host_camera_mode() == 0, "standalone cam 1 step not enough")
-- 第 2 步：phase 2 (look_ahead = 13, mode=3) -> 确认 mode 3！
SIM_TIME = 51.0
cam_state.look_ahead = 13
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
check(HellBoxRoomGate.host_camera_mode() == 3, "standalone cam confirmed mode 3")
check(HellBoxCameraLink.read_settings() == 3, "批次 0c: camera_link follows standalone host mode 3 even in plain room")

-- 房主死亡时保持 mode 3 不掉分屏
SIM_TIME = 53.0
host_avatar._states.health.is_dead = true
cam_state.active = true
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
check(HellBoxRoomGate.host_camera_mode() == 3, "standalone cam stays 3 while host dead")

-- 房主复活并切到 mode 1（仅解视角，偶数 look_ahead）
SIM_TIME = 54.0
host_avatar._states.health.is_dead = false
cam_state.active = false
cam_state.is_reverse = true
cam_state.look_ahead = 14 -- phase 3, mode 1 (even)
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
SIM_TIME = 54.5
cam_state.look_ahead = 8 -- phase 0, mode 1
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
SIM_TIME = 55.0
cam_state.look_ahead = 10 -- phase 1, mode 1
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
check(HellBoxRoomGate.host_camera_mode() == 1, "standalone cam tracks mode 1")
check(HellBoxCameraLink.read_settings() == 3, "批次 0d: host on standalone mode 1 -> guest still uses full mode 3 (视角 + 位置)")

-- 房主活着且关掉分屏（active=true）-> 客机立即回 0
SIM_TIME = 56.0
cam_state.active = true
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
check(HellBoxRoomGate.host_camera_mode() == 0, "standalone cam clears when host active=true")
check(HellBoxCameraLink.read_settings() == 0, "camera_link clears to 0 when standalone host turns off")

-- ============================================================================
-- 测试 5：人质保护看房主（不叠层、房主关分屏走原版、房主开分屏走保护）
-- ============================================================================
NetworkGlobal.lobby = make_lobby("LOB_HOST", true)
HellBoxFollow.refresh()
own_split = false
-- 模拟进入任务后 runtime.luac 的 escort.tick 包装了 NpcEscortComponent.update_derived_master
local runtime_escort_wrapper_1 = function(...)
	escort_wrapped_calls = escort_wrapped_calls + 1
	return "protected"
end
NpcEscortComponent.update_derived_master = runtime_escort_wrapper_1
HellBoxCameraLink.sync_escort_gate()

-- 房主没开分头行动 -> 调原版
escort_native_calls, escort_wrapped_calls = 0, 0
local r1 = NpcEscortComponent.update_derived_master()
check(r1 == "native" and escort_native_calls == 1 and escort_wrapped_calls == 0, "escort off when host split off")

-- 房主开了分头行动 -> 调保护
own_split = true
local r2 = NpcEscortComponent.update_derived_master()
check(r2 == "protected" and escort_wrapped_calls == 1, "escort on when host split on")

-- 离开任务回飞船 -> 还原成真正的原版函数（防第 2 局叠层）
Boot.state_machine = { current_state_name = "menu", state = {} }
HellBoxCameraLink.sync_escort_gate()
check(NpcEscortComponent.update_derived_master == orig_escort_fn, "escort restored to orig_native outside game")

-- 第 2 局再次包装，确认不叠层
Boot.state_machine = { current_state_name = "game", state = fake_game }
NpcEscortComponent.update_derived_master = runtime_escort_wrapper_1
HellBoxCameraLink.sync_escort_gate()
own_split = false
escort_native_calls, escort_wrapped_calls = 0, 0
check(NpcEscortComponent.update_derived_master() == "native" and escort_native_calls == 1, "escort round 2 works cleanly")

-- ============================================================================
-- 测试 6：房主活跃自定义卡发布进房间数据 hellbox_cmod_cards & 客机读出
-- ============================================================================
-- 加载 custom_modifiers.lua 和 hellbox_play.lua 的关键同步通路
load_mod("mod/src/custom_modifiers.lua")
check(type(CustomModifiersMod.apply_cards) == "function", "CustomModifiersMod.apply_cards exists")
CustomModifiersMod.apply_cards("HBC1|cm_1^鱼跃核爆^每次鱼跃爆炸^H1abc|cm_2^低重力^跳跃更高^")
check(CustomModifiersMod.cards_str == "HBC1|cm_1^鱼跃核爆^每次鱼跃爆炸^H1abc|cm_2^低重力^跳跃更高^", "apply_cards stores string")

HellBoxPlay = nil
load_mod("mod/src/hellbox_play.lua")
NetworkGlobal.lobby = make_lobby("LOB_CARDS", true)
HellBoxPlay.off = false
SIM_TIME = 100
HellBoxPlay.refresh_role("menu", {})
check(SteamLobby.data("LOB_CARDS", "hellbox_cmod_cards") == "HBC1|cm_1^鱼跃核爆^每次鱼跃爆炸^H1abc|cm_2^低重力^跳跃更高^",
	"host publishes hellbox_cmod_cards: " .. tostring(SteamLobby.data("LOB_CARDS", "hellbox_cmod_cards")))

-- 客机读出 hellbox_cmod_cards
NetworkGlobal.lobby = make_lobby("LOB_CARDS", false, "host_cards")
HellBoxPlay.refresh_role("menu", {})
check(HellBoxPlay.host_cmod_cards == "HBC1|cm_1^鱼跃核爆^每次鱼跃爆炸^H1abc|cm_2^低重力^跳跃更高^",
	"guest reads host_cmod_cards: " .. tostring(HellBoxPlay.host_cmod_cards))

-- 房主关 HellBox -> 清空 hellbox_cmod_cards
NetworkGlobal.lobby = make_lobby("LOB_CARDS", true)
HellBoxPlay.off = true
SIM_TIME = 105
HellBoxPlay.refresh_role("menu", {})
check(SteamLobby.data("LOB_CARDS", "hellbox_cmod_cards") == "",
	"host off clears hellbox_cmod_cards: " .. tostring(SteamLobby.data("LOB_CARDS", "hellbox_cmod_cards")))

-- ============================================================================
-- 测试 7：hellbox_qol.lua 的 drop（跟随开/关但客机自选按键和顺序）与 supply（跟随开/关但客机自选按键）
-- ============================================================================
local qol_cmds = {}
local pressed_keys = {}
KEYBOARD_MOUSE_PAD_NUMBER = 0
Window = { has_focus = function() return true end }
Keyboard = {
	button_index = function(k) return k end,
	pressed = function(idx) return pressed_keys[idx] == true end,
}
InputRebinder = { keybindings = { keyboard_mouse = {} } }
InventoryComponent = { has_full_ammo = function() return false end }
Unit.is_a = function(u, path) return u and u._path == path end
EntityAux.has_component_master = function(u, comp) return u and u._master and u._master[comp] == true end
EntityAux.state_master_interface = function(u, comp) return u and u._iface and u._iface[comp] end
EntityAux.state_master = function() return nil end
EntityAux.queue_command_master = function(u, comp, cmd, arg)
	qol_cmds[#qol_cmds + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
end
CharacterComponent = { handle_communication = function() end }
local qol_unit = { _alive = true, _owned = true }
local qol_pack = {
	_alive = true,
	_path = "equipment/wep_ammo_backpack_01",
	_master = { ammo_backpack = true },
	_iface = { backpack = { num_uses = 2 } },
}
local qol_sup = { _alive = true }
local qol_game_state = {
	paused = false,
	players = {
		{
			pad_number = KEYBOARD_MOUSE_PAD_NUMBER,
			player_go = {
				exists = function() return true end,
				get = function(_, k) return k == "avatar_unit" and qol_unit or nil end,
			},
		},
	},
}
Boot.state_machine = {
	current_state_name = "game",
	state = qol_game_state,
	get_current_state = function() return qol_game_state end,
}

load_mod("mod/src/hellbox_qol.lua", {
	['"@HELLBOX_OPTIONS@"'] = '{drop=false, drop_key="z", drop_first="weapon", supply=false, supply_key="7"}',
})
-- 触发 install_hooks
WorldManager.update(WorldManager, 0.016)
SIM_TIME = 120
WorldManager.update(WorldManager, 0.016)

local qol_data = {
	state = {
		current_state = { name = "CharacterStateIdle" },
		inventory_state = { current_weapon = nil, support_weapon = qol_sup, backpack = qol_pack },
	},
}

-- 场景 A：客机本机 drop=false, supply=false，但房主开 drop=1, supply=1；客机按自己选的 z 和 7 生效且先丢 weapon！
SteamLobby.set_data("LOB_QOL", "hellbox_follow", "HBF1|carry=0;drop=1;supply=1;dh_hidden=0;eight_players=0;split=0")
NetworkGlobal.lobby = make_lobby("LOB_QOL", false, "host_qol")
HellBoxAlive._on = true
SIM_TIME = 125
HellBoxFollow.refresh()
qol_cmds = {}
pressed_keys = { z = true, ["7"] = true }
CharacterComponent.handle_communication(CharacterComponent, qol_unit, qol_data, false)
local saw_drop_weapon, saw_supply_used = false, false
for _, c in ipairs(qol_cmds) do
	if c.comp == "inventory" and c.cmd == "drop" and c.arg == "support_weapon" then saw_drop_weapon = true end
	if c.comp == "ammo_backpack" and c.cmd == "backpack_used" then saw_supply_used = true end
end
check(saw_drop_weapon, "qol drop follows host ON while keeping client drop_key='z' and drop_first='weapon'")
check(saw_supply_used, "qol supply follows host ON while keeping client supply_key='7'")

-- 场景 B：房主关 drop=0, supply=0，即使客机本机改 true 也不生效！
HellBoxOptions.drop = true
HellBoxOptions.supply = true
SteamLobby.set_data("LOB_QOL", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0")
SIM_TIME = 130
HellBoxFollow.refresh()
qol_cmds = {}
CharacterComponent.handle_communication(CharacterComponent, qol_unit, qol_data, false)
check(#qol_cmds == 0, "qol drop & supply blocked when host OFF even if local is true")

-- ============================================================================
-- 批次 0 房间规则新增测试（A～H）
-- ============================================================================

-- A：原版房主（房间数据全空）-> vanilla / plain_guest=true，客机本机全开也一律按原版
NetworkGlobal.lobby = make_lobby("LOB_VANILLA", false, "host_vanilla")
HellBoxAlive._on = true
HellBoxCarryOn = true
HellBoxOptions.drop = true
HellBoxOptions.supply = true
HellBoxOptions.dh_hidden = true
HellBoxOptions.eight_players = true
SIM_TIME = 150
HellBoxFollow.refresh()
check(HellBoxRoomGate.room_kind() == "vanilla", "A: vanilla host room_kind == vanilla, got " .. tostring(HellBoxRoomGate.room_kind()))
check(HellBoxRoomGate.plain_guest() == true, "A: vanilla host plain_guest == true")
check(HellBoxFollow.has_host() == false, "A: vanilla host has_host == false")
for _, entry in ipairs(HellBoxFollow.registry) do
	local v, fh = HellBoxFollow.get(entry.key, true)
	check(v == false and fh == true, "A: vanilla guest HellBoxFollow.get(" .. entry.key .. ", true) -> false, true")
end
local v_unk, fh_unk = HellBoxFollow.get("unregistered_key", "local_keep")
check(v_unk == "local_keep" and fh_unk == false, "A: vanilla guest unregistered key keeps local_val, false")
check(HellBox8P.effective() == false, "A: vanilla guest 8p effective == false")
check(Level.get_data({}, "objective_hidden_data") == "HIDDEN_TABLE", "A: vanilla guest dh_hidden returns vanilla value")
qol_cmds = {}
CharacterStateCarry.on_enter({}, {}, 0, {})
local saw_vanilla_carry_disable = false
for _, c in ipairs(qol_cmds) do
	if c.comp == "interactor" and c.cmd == "set_enabled" and c.arg == false then
		saw_vanilla_carry_disable = true
	end
end
check(saw_vanilla_carry_disable == true, "A: vanilla guest carry_vehicle falls back to vanilla")

-- 同时验证 custom_modifiers.is_off() 在普通房间返回关闭（param 返回默认值）
CustomModifiersMod.mods.test_plain_key = 99
check(CustomModifiersMod.param("test_plain_key", 1) == 1, "A: vanilla guest CustomModifiersMod.param returns default")
CustomModifiersMod.mods.test_plain_key = nil

-- B：房主装了 HellBox 但关着（hellbox_follow 全 0 且 hb_on=0；就算 hellbox_play 有残留串也算 hellbox_off）
SteamLobby.set_data("LOB_HB_OFF", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=0")
SteamLobby.set_data("LOB_HB_OFF", "hellbox_play", "1|1|reload_surprise|marksman|ghost_town")
SteamLobby.set_data("LOB_HB_OFF", "hellbox_cmod", HellBoxPlay.cmod_hash("H1sync"))
NetworkGlobal.lobby = make_lobby("LOB_HB_OFF", false, "host_hb_off")
HellBoxPlay.off = false
HellBoxPlay.cfg = { custom = true, follow = true, events = { marksman = true }, env = "", cond = "" }
SIM_TIME = 155
HellBoxFollow.refresh()
check(HellBoxRoomGate.room_kind() == "hellbox_off", "B: host HellBox off room_kind == hellbox_off, got " .. tostring(HellBoxRoomGate.room_kind()))
check(HellBoxRoomGate.plain_guest() == true, "B: host HellBox off plain_guest == true")
check(HellBoxFollow.has_host("carry") == false, "B: host HellBox off has_host == false")
HellBoxPlay.refresh_role("menu", {})
check(HellBoxPlay.eff and HellBoxPlay.eff.custom == false, "B: plain guest HellBoxPlay.eff forced to NOTHING")
check(HellBoxPlay.cmod_match("H1sync") == false, "B: plain guest cmod_match returns false even if hash matches")

-- C：房主 HellBox 开着（hb_on=1）-> hellbox / plain_guest=false，正常跟随
SteamLobby.set_data("LOB_HB_ON", "hellbox_follow", "HBF1|carry=1;drop=1;supply=1;dh_hidden=1;eight_players=1;split=1;hb_on=1")
SteamLobby.set_data("LOB_HB_ON", "hellbox_cmod", HellBoxPlay.cmod_hash("H1sync"))
NetworkGlobal.lobby = make_lobby("LOB_HB_ON", false, "host_hb_on")
HellBoxCarryOn = false
HellBoxOptions.drop = false
HellBoxOptions.supply = false
HellBoxOptions.dh_hidden = false
HellBoxOptions.eight_players = false
SIM_TIME = 160
HellBoxFollow.refresh()
check(HellBoxRoomGate.room_kind() == "hellbox", "C: host HellBox on room_kind == hellbox, got " .. tostring(HellBoxRoomGate.room_kind()))
check(HellBoxRoomGate.plain_guest() == false, "C: host HellBox on plain_guest == false")
for _, k in ipairs({ "carry", "drop", "supply", "dh_hidden", "eight_players", "split" }) do
	local v, fh = HellBoxFollow.get(k, false)
	check(v == true and fh == true, "C: hellbox guest follows host ON for " .. k)
end
HellBoxPlay.refresh_role("menu", {})
check(HellBoxPlay.cmod_match("H1sync") == true, "C: hellbox guest cmod_match passes when hash matches")

-- D：2026-12-03 版房主（hellbox_follow 没有 hb_on 键）-> 兼容判为 hellbox
SteamLobby.set_data("LOB_1203", "hellbox_follow", "HBF1|carry=1;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0")
NetworkGlobal.lobby = make_lobby("LOB_1203", false, "host_1203")
SIM_TIME = 165
HellBoxFollow.refresh()
check(HellBoxRoomGate.room_kind() == "hellbox", "D: 12-03 host without hb_on -> hellbox, got " .. tostring(HellBoxRoomGate.room_kind()))
check(HellBoxRoomGate.plain_guest() == false, "D: 12-03 host plain_guest == false")

-- 老版仅有 hb8 键的房主 -> 仍算 hellbox（而 hb8 为空白则算 vanilla）
SteamLobby.set_data("LOB_OLD8P", "hb8", "1")
NetworkGlobal.lobby = make_lobby("LOB_OLD8P", false, "host_old8p")
SIM_TIME = 167
check(HellBoxRoomGate.room_kind() == "hellbox", "D2: legacy hb8=1 host -> hellbox")
SteamLobby.set_data("LOB_OLD8P_OFF", "hb8", " ")
NetworkGlobal.lobby = make_lobby("LOB_OLD8P_OFF", false, "host_old8p_off")
SIM_TIME = 169
check(HellBoxRoomGate.room_kind() == "vanilla", "D3: legacy hb8=' ' host -> vanilla")

-- E：只开单独版 CameraCTRL 的房主 -> room_kind == "camera", plain_guest == true；
-- camera_link 通过 host_camera_mode() 照常跟随（原测试 4 已完整覆盖模式 3/1 与关闭切换，这里复核房间类型与跟随共存）
NetworkGlobal.lobby = make_lobby("LOB_STANDALONE", false, "host_cam_peer")
Boot.state_machine = { current_state_name = "game", state = fake_game }
host_avatar._states.health.is_dead = false
cam_state.active = false
cam_state.is_reverse = true
cam_state.look_ahead = 9
SIM_TIME = 175.0
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
cam_state.look_ahead = 11
SIM_TIME = 175.5
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
cam_state.look_ahead = 13
SIM_TIME = 176.0
HellBoxRoomGate.watch_camera(NetworkGlobal.lobby)
SIM_TIME = 178.0
HellBoxFollow.refresh()
check(HellBoxRoomGate.room_kind() == "camera", "E: standalone CameraCTRL host room_kind == camera, got " .. tostring(HellBoxRoomGate.room_kind()))
check(HellBoxRoomGate.plain_guest() == true, "E: standalone CameraCTRL host plain_guest == true")
check(HellBoxCameraLink.read_settings() == 3, "E（批次 0c）: camera_link follows standalone host (mode 3) in camera plain room")
-- 同时本机 carry/dh_hidden 在 camera 房间也被拦截
HellBoxCarryOn = true
HellBoxOptions.dh_hidden = true
local vc, fhc = HellBoxFollow.get("carry", true)
check(vc == false and fhc == true, "E: standalone camera room blocks HellBoxFollow carry")
check(Level.get_data({}, "objective_hidden_data") == "HIDDEN_TABLE", "E: standalone camera room blocks dh_hidden")

-- F：进房拦人（假 StateMenu，通过 WorldManager.update 每秒 tick 幂等补装钩子）
local orig_join_calls = 0
local denied_msgs = {}
StateMenu = {
	rpc_on_join_request = function(self, peer, game_hash, engine_hash, np_id, num_local)
		orig_join_calls = orig_join_calls + 1
	end,
}
local fake_menu = {
	network_router = {
		transmit_to = function(_self, peer, rpc, reason)
			denied_msgs[#denied_msgs + 1] = { peer = peer, rpc = rpc, reason = reason }
		end,
	},
}
SIM_TIME = 185.0
WorldManager.update(WorldManager, 0.016)
check(rawget(StateMenu, "_hb_gate_join") == true, "F: StateMenu join gate hooked via WorldManager.update tick")

-- 清理各模块状态，逐一测试拦人与放行条件
Boot.state_machine = { current_state_name = "menu", state = {} }
HellBoxAlive._on = true
HellBoxNetPlayState.active = false
HellBoxPlay.off = false
HellBoxPlay.armed = nil
HellBoxPlay.used = nil
HellBoxPlay.frozen = nil
HellBoxPlay.cfg = { custom = false, events = {}, env = "", cond = "" }
CustomModifiersMod.mech = {}
CustomModifiersMod.world = {}
CustomModifiersMod.mods = {}
CustomModifiersMod.rules = {}
HellBoxCarryOn = false
HellBoxOptions.drop = false
HellBoxHostLoadout = nil
NetworkGlobal.lobby = make_lobby("LOB_GATE_HOST", true)
SIM_TIME = 190.0

-- F1：房主 + HellBox 开 + hex（玩法开启）+ 无标记 engine_hash -> 拦截并发送 wrong_version
HellBoxPlay.cfg = { custom = true, events = { emp = true }, env = "", cond = "" }
HellBoxPlay.refresh_role("menu", {})
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "peer_vanilla", "gh", "vanilla_eh", "np1", 1)
check(orig_join_calls == 0, "F1: non-HellBox denied in hex room (orig not called)")
check(#denied_msgs == 1 and denied_msgs[1].rpc == "rpc_on_join_denied" and denied_msgs[1].reason == "network_join_denied_wrong_version",
	"F1: sent rpc_on_join_denied with network_join_denied_wrong_version")

-- F2：同上，但 engine_hash 带 |hbx 或 |hb8|hb13 -> 放行
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "peer_hbx", "gh", "vanilla_eh|hbx", "np2", 1)
StateMenu.rpc_on_join_request(fake_menu, "peer_hb13", "gh", "vanilla_eh|hb8|hb13", "np3", 1)
check(orig_join_calls == 2 and #denied_msgs == 0, "F2: clients with |hbx and |hb8|hb13 allowed")

-- F3：房主 + HellBox 关 -> 放行
HellBoxAlive._on = false
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "peer_vanilla", "gh", "vanilla_eh", "np4", 1)
check(orig_join_calls == 1 and #denied_msgs == 0, "F3: host HellBox off allows non-HellBox")
HellBoxAlive._on = true

-- F4：房主 + 不 hex（play / data / limit 全关，即使开着 carry / drop / 真训练场）-> 放行
HellBoxPlay.cfg = { custom = false, events = {}, env = "", cond = "" }
HellBoxCarryOn = false
HellBoxOptions.drop = false
local is_hex_off, reasons_off = HellBoxRoomGate.hex_room()
check(is_hex_off == false and reasons_off == "", "F4: non-hex room hex_room() == false, got " .. tostring(reasons_off))
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "peer_vanilla", "gh", "vanilla_eh", "np5", 1)
check(orig_join_calls == 1 and #denied_msgs == 0, "F4: non-hex room allows non-HellBox")

-- F4b：批次 0b 新规：只开带箱子上车 / 丢支援装备 / 真训练场不算「开了玩法」，原版玩家可进
HellBoxCarryOn = true
HellBoxOptions.drop = true
HellBoxPlay.armed = "trial_123"
HellBoxPlay.used = "trial_456"
local is_hex_local_trial, reasons_lt = HellBoxRoomGate.hex_room()
check(is_hex_local_trial == false and reasons_lt == "", "F4b: carry/drop/trial alone do not make hex_room true, got " .. tostring(reasons_lt))
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "peer_vanilla_lt", "gh", "vanilla_eh", "np5b", 1)
check(orig_join_calls == 1 and #denied_msgs == 0, "F4b: carry/drop/trial room allows non-HellBox")
HellBoxCarryOn = false
HellBoxOptions.drop = false
HellBoxPlay.armed = nil
HellBoxPlay.used = nil

-- F5：自己是客机 -> 放行
HellBoxPlay.cfg = { custom = true, events = { emp = true }, env = "", cond = "" }
NetworkGlobal.lobby = make_lobby("LOB_GATE_GUEST", false, "other_host")
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "peer_vanilla", "gh", "vanilla_eh", "np6", 1)
check(orig_join_calls == 1 and #denied_msgs == 0, "F5: guest never denies join requests")

-- F6：补充核对 hex_room 的 play / limit 触发项（不再含 trial）
NetworkGlobal.lobby = make_lobby("LOB_GATE_HOST", true)
HellBoxPlay.refresh_role("menu", {})
HellBoxCarryOn = false
HellBoxPlay.cfg = { custom = true, events = { emp = true }, env = "", cond = "" }
HellBoxPlay.armed = "trial_123"
HellBoxHostLoadout = { role = "host", rule = { perk = "perk_cardio", s = {} } }
local hx, hr = HellBoxRoomGate.hex_room()
check(hx == true and hr:find("play", 1, true) and hr:find("limit", 1, true) and not hr:find("trial", 1, true),
	"F6: hex_room collects play/limit without trial, got " .. tostring(hr))
HellBoxPlay.cfg = { custom = false, events = {}, env = "", cond = "" }
HellBoxPlay.armed = nil
HellBoxHostLoadout = nil

-- G：engine_hash 标记（8p 装着时不动；8p 没装时开加 |hbx、关去掉、反复调用不叠加）
HellBoxAlive._on = true
HellBox8P.on = true
BUILD_ENGINE_HASH = "eng_8p|hb8|hb13"
HellBoxRoomGate.mark_engine_hash()
check(BUILD_ENGINE_HASH == "eng_8p|hb8|hb13", "G1: room_gate does not touch engine_hash when HellBox8P.on == true")

HellBox8P.on = false
HellBoxRoomGate.base_engine_hash = nil
BUILD_ENGINE_HASH = "eng_plain"
HellBoxRoomGate.mark_engine_hash()
check(BUILD_ENGINE_HASH == "eng_plain|hbx", "G2: adds |hbx when 8p off and HellBox alive, got " .. tostring(BUILD_ENGINE_HASH))
HellBoxRoomGate.mark_engine_hash()
check(BUILD_ENGINE_HASH == "eng_plain|hbx", "G3: repeated mark_engine_hash does not stack |hbx")
HellBoxAlive._on = false
HellBoxRoomGate.mark_engine_hash()
check(BUILD_ENGINE_HASH == "eng_plain", "G4: removes |hbx when HellBox off, got " .. tostring(BUILD_ENGINE_HASH))
HellBoxAlive._on = true
HellBoxRoomGate.mark_engine_hash()
check(BUILD_ENGINE_HASH == "eng_plain|hbx", "G5: restores |hbx when HellBox turns back on")
HellBox8P.on = true

-- H：HellBoxDataLive.spawn_changed 与 hex_data()
load_mod("mod/src/data_live.lua")
check(type(HellBoxDataLive.spawn_changed) == "function", "H: HellBoxDataLive.spawn_changed exists")
local c1, u1 = HellBoxDataLive.spawn_changed("cap=-1")
check(c1 == false and u1 == true, "H1: cap=-1 -> uncapped")
local c2, u2 = HellBoxDataLive.spawn_changed("g=mult;multg=2")
check(c2 == true and u2 == false, "H2: g=mult;multg=2 -> changed")
local c3, u3 = HellBoxDataLive.spawn_changed("g=orig;cap=16")
check(c3 == false and u3 == false, "H3: g=orig;cap=16 -> neither")
local c4, u4 = HellBoxDataLive.spawn_changed("v=only")
check(c4 == true and u4 == false, "H4: v=only -> changed")
local c5, u5 = HellBoxDataLive.spawn_changed("cap=32")
check(c5 == true and u5 == false, "H5: cap=32 -> changed")
local c6, u6 = HellBoxDataLive.spawn_changed("v=none;vn=2")
check(c6 == true and u6 == false, "H6: v=none -> changed")
local c7, u7 = HellBoxDataLive.spawn_changed("spread=1")
check(c7 == true and u7 == false, "H7: spread=1 -> changed")

-- 验证 hex_data() 忽略 cmod_sync / cmod_cards / seq / guest_mirror 与 reset，识别真实数据改项及 spawn 破限
HellBoxDataLive.raw = {
	seq = "5",
	cmod_sync = "H1abc",
	cmod_cards = "HBC1|x",
	guest_mirror = "1",
	params = "reset",
	weapon = "",
	["spawn.bugs"] = "g=orig;cap=16",
}
local hd0, hl0 = HellBoxDataLive.hex_data()
check(hd0 == false and hl0 == "", "H8: hex_data ignores reset/seq/cmod_sync/orig spawn, got " .. tostring(hl0))

HellBoxDataLive.raw = {
	seq = "6",
	params = "common=health*2",
	mech = "vip=1",
	["spawn.bugs"] = "cap=-1",
	["spawn.cyborgs"] = "g=orig;cap=16",
}
local hd1, hl1 = HellBoxDataLive.hex_data()
check(hd1 == true and hl1 == "params,mech,spawn.bugs", "H9: hex_data reports changed keys, got " .. tostring(hl1))
local hx_d, hr_d = HellBoxRoomGate.hex_room()
check(hx_d == true and hr_d == "data(params,mech,spawn.bugs)", "H10: hex_room formats data(...) reason, got " .. tostring(hr_d))

-- I：补充核对 host_loadout 在普通房间客机下 G.rule == nil，在 HellBox 房间正常跟随
LoadoutSettings = { get_item = function(_, name) return { name = name } end }
HellBoxHostLoadout = nil
load_mod("mod/src/host_loadout.lua")
SteamLobby.set_data("LOB_LO_PLAIN", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=0")
SteamLobby.set_data("LOB_LO_PLAIN", "hellbox_lo", "1|perk_cardio|||||")
NetworkGlobal.lobby = make_lobby("LOB_LO_PLAIN", false, "host_lo_off")
HellBoxPlay.cfg.follow = true
SIM_TIME = 210
WorldManager.update(WorldManager, 2.0)
check(HellBoxHostLoadout.role == "guest" and HellBoxHostLoadout.host_rule ~= nil and HellBoxHostLoadout.rule == nil,
	"I1: host_loadout clears G.rule in hellbox_off plain room")

SteamLobby.set_data("LOB_LO_HB", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=1")
SteamLobby.set_data("LOB_LO_HB", "hellbox_lo", "1|perk_cardio|||||")
NetworkGlobal.lobby = make_lobby("LOB_LO_HB", false, "host_lo_on")
SIM_TIME = 215
WorldManager.update(WorldManager, 2.0)
check(HellBoxHostLoadout.role == "guest" and HellBoxHostLoadout.rule ~= nil and HellBoxHostLoadout.rule.perk == "perk_cardio",
	"I2: host_loadout follows host rule in active hellbox room")

-- ============================================================================
-- 批次 0b：房里有普通玩家（mixed）+ 模块联动 + 普通房间分屏关闭
-- ============================================================================
local function mk_player(peer, owned)
	return {
		player_go = {
			exists = function() return true end,
			owned = function() return owned == true end,
			owner = function() return peer end,
		},
	}
end
local function mk_reserved(peer)
	return {
		player_go = { exists = function() return false end },
		reserved_info = { peer_id = peer },
	}
end

local mix_state = { players = {} }
Boot.state_machine = {
	current_state_name = "menu",
	state = mix_state,
	get_current_state_name = function() return Boot.state_machine.current_state_name end,
	get_current_state = function() return Boot.state_machine.state end,
}
HellBoxAlive._on = true
HellBoxNetPlayState.active = false
HellBoxPlay.off = false
HellBoxPlay.cfg = { custom = false, events = {}, env = "", cond = "" }
HellBoxDataLive.raw = {}
HellBoxHostLoadout.file_rule = nil
HellBoxHostLoadout.rule = nil

-- M1：房主 + 已被接受的无标记 engine_hash 玩家 -> mixed=true, play_blocked=true, hex_room=(false, "mixed")
NetworkGlobal.lobby = make_lobby("LOB_MIX_1", true)
SIM_TIME = 300.0
StateMenu.rpc_on_join_request(fake_menu, "p_van1", "gh", "vanilla_eh", "np_v1", 1)
mix_state.players = { mk_player("me_peer_000001", true), mk_player("p_van1", false) }
SIM_TIME = 301.2
check(HellBoxRoomGate.mixed() == true, "M1: accepted vanilla peer sets mixed() == true")
check(HellBoxRoomGate.play_blocked() == true, "M1: play_blocked() == true when mixed")
local pp1 = HellBoxRoomGate.plain_peers()
check(#pp1 == 1 and pp1[1] == "p_van1", "M1: plain_peers() contains p_van1")
-- 即使此时开了 data，hex_room() 仍返回 false, "mixed"（不拦新来的原版）
HellBoxDataLive.raw = { params = "common=health*2" }
local mhx, mhr = HellBoxRoomGate.hex_room()
check(mhx == false and mhr == "mixed", "M1: hex_room() returns false, 'mixed' when mixed, got " .. tostring(mhx) .. "," .. tostring(mhr))
HellBoxDataLive.raw = {}

-- M2：成员数据 hb_alive=1 不算普通玩家；hb_alive=0（就算 engine_hash 带 |hbx）算普通玩家
NetworkGlobal.lobby = make_lobby("LOB_MIX_2", true)
SIM_TIME = 305.0
StateMenu.rpc_on_join_request(fake_menu, "p_hb_on", "gh", "eh|hbx", "np_h1", 1)
StateMenu.rpc_on_join_request(fake_menu, "p_hb_off", "gh", "eh|hbx", "np_h2", 1)
set_peer_member("LOB_MIX_2", "p_hb_on", "hb_alive", "1")
mix_state.players = { mk_player("me_peer_000001", true), mk_player("p_hb_on", false) }
SIM_TIME = 306.5
check(HellBoxRoomGate.mixed() == false, "M2a: peer with hb_alive=1 is not plain")
set_peer_member("LOB_MIX_2", "p_hb_off", "hb_alive", "0")
mix_state.players = { mk_player("me_peer_000001", true), mk_player("p_hb_on", false), mk_player("p_hb_off", false) }
SIM_TIME = 308.0
check(HellBoxRoomGate.mixed() == true, "M2b: peer with hb_alive=0 (even with |hbx) is plain")
local pp2 = HellBoxRoomGate.plain_peers()
check(#pp2 == 1 and pp2[1] == "p_hb_off", "M2b: plain_peers lists p_hb_off")

-- M3：本地分屏 2P（owned=true）不算普通玩家
mix_state.players = { mk_player("me_peer_000001", true), mk_player("local_2p", true) }
SIM_TIME = 310.0
check(HellBoxRoomGate.mixed() == false, "M3: local 2P (owned=true) is not plain")

-- M4：无任何信息的新人（例如房主迁移后）10 秒内不算，超过 10 秒算普通玩家
NetworkGlobal.lobby = make_lobby("LOB_MIX_4", true)
mix_state.players = { mk_player("me_peer_000001", true), mk_player("p_unknown", false) }
SIM_TIME = 320.0
check(HellBoxRoomGate.mixed() == false, "M4a: unknown peer within 0s is not plain yet")
SIM_TIME = 329.5
check(HellBoxRoomGate.mixed() == false, "M4b: unknown peer within 9.5s is still not plain")
SIM_TIME = 330.5
check(HellBoxRoomGate.mixed() == true, "M4c: unknown peer after 10.5s becomes plain")

-- M5：普通玩家走了 -> 1 秒缓存内保持、1 秒后 mixed() 变回 false
mix_state.players = { mk_player("me_peer_000001", true) }
SIM_TIME = 330.8
check(HellBoxRoomGate.mixed() == true, "M5a: mixed() cached within 1s")
SIM_TIME = 331.6
check(HellBoxRoomGate.mixed() == false, "M5b: mixed() turns false after 1s when plain peer leaves")

-- M6：本机 HellBox 关着 / 回放 / 当客机 -> mixed() 为 false
mix_state.players = { mk_player("me_peer_000001", true), mk_player("p_unknown", false) }
SIM_TIME = 333.0
check(HellBoxRoomGate.mixed() == true, "M6 setup: mixed true again")
HellBoxAlive._on = false
SIM_TIME = 334.5
check(HellBoxRoomGate.mixed() == false, "M6a: mixed() false when local HellBox off")
HellBoxAlive._on = true
HellBoxNetPlayState.active = true
SIM_TIME = 336.0
check(HellBoxRoomGate.mixed() == false, "M6b: mixed() false when replaying")
HellBoxNetPlayState.active = false
NetworkGlobal.lobby = make_lobby("LOB_MIX_GUEST", false, "other_host")
SIM_TIME = 337.5
check(HellBoxRoomGate.mixed() == false, "M6c: mixed() false when guest")

-- M7：只在 reserved_info 里（刚被接受、尚未生成 player_go）的原版玩家也算
NetworkGlobal.lobby = make_lobby("LOB_MIX_7", true)
SIM_TIME = 340.0
StateMenu.rpc_on_join_request(fake_menu, "p_res_van", "gh", "vanilla_eh", "np_r1", 1)
mix_state.players = { mk_player("me_peer_000001", true), mk_reserved("p_res_van") }
SIM_TIME = 341.5
check(HellBoxRoomGate.mixed() == true, "M7: vanilla peer in reserved_info sets mixed() == true")

-- M8：被拒的人（没有进 players）不算
NetworkGlobal.lobby = make_lobby("LOB_MIX_8", true)
HellBoxDataLive.raw = { params = "common=health*2" }
mix_state.players = { mk_player("me_peer_000001", true) }
SIM_TIME = 345.0
check(HellBoxRoomGate.mixed() == false, "M8 setup: empty room mixed false")
orig_join_calls = 0
denied_msgs = {}
StateMenu.rpc_on_join_request(fake_menu, "p_denied_van", "gh", "vanilla_eh", "np_d1", 1)
check(orig_join_calls == 0 and #denied_msgs == 1, "M8: vanilla denied by hex_room")
SIM_TIME = 346.5
check(HellBoxRoomGate.mixed() == false, "M8: denied peer (not in players) does not trigger mixed()")
HellBoxDataLive.raw = {}

-- M9：换房间清空 join_hb 和 peer_first_seen
check(HellBoxRoomGate.join_hb["p_denied_van"] == false, "M9 setup: join_hb recorded p_denied_van in LOB_MIX_8")
NetworkGlobal.lobby = make_lobby("LOB_MIX_9", true)
SIM_TIME = 348.0
check(HellBoxRoomGate.mixed() == false, "M9: lobby change resets mixed")
check(HellBoxRoomGate.join_hb["p_denied_van"] == nil, "M9: lobby change clears join_hb")
check(next(HellBoxRoomGate.peer_first_seen) == nil, "M9: lobby change clears peer_first_seen")

-- M10：成员数据 hb_alive 每秒写、值不变不重复写、关 HellBox 写 0、再开写 1、换房重写
NetworkGlobal.lobby = make_lobby("LOB_ALIVE_1", true)
HellBoxAlive._on = true
MEMBER_WRITES = 0
HellBoxRoomGate.alive_pub = nil
HellBoxRoomGate.alive_pub_lobby = nil
SIM_TIME = 360.0
WorldManager.update(WorldManager, 0.016)
local w1 = MEMBER_WRITES
check(w1 == 1 and SteamLobby.member_data("LOB_ALIVE_1", "me_peer_000001", "hb_alive") == "1",
	"M10a: writes hb_alive=1 via WorldManager.update")
SIM_TIME = 362.0
WorldManager.update(WorldManager, 0.016)
check(MEMBER_WRITES == w1, "M10b: does not redundantly rewrite unchanged hb_alive")
HellBoxAlive._on = false
SIM_TIME = 364.0
WorldManager.update(WorldManager, 0.016)
check(MEMBER_WRITES == w1 + 1 and SteamLobby.member_data("LOB_ALIVE_1", "me_peer_000001", "hb_alive") == "0",
	"M10c: writes hb_alive=0 when HellBox turns off")
HellBoxAlive._on = true
SIM_TIME = 366.0
WorldManager.update(WorldManager, 0.016)
check(MEMBER_WRITES == w1 + 2 and SteamLobby.member_data("LOB_ALIVE_1", "me_peer_000001", "hb_alive") == "1",
	"M10d: writes hb_alive=1 when HellBox turns back on")
NetworkGlobal.lobby = make_lobby("LOB_ALIVE_2", true)
SIM_TIME = 368.0
WorldManager.update(WorldManager, 0.016)
check(MEMBER_WRITES == w1 + 3 and SteamLobby.member_data("LOB_ALIVE_2", "me_peer_000001", "hb_alive") == "1",
	"M10e: rewrites hb_alive on lobby change")

-- M11：模块联动（CustomModifiersMod / HellBoxDataLive / HellBoxPlay / HellBoxHostLoadout / HellBoxCameraLink）
NetworkGlobal.lobby = make_lobby("LOB_LINK", true)
HellBoxAlive._on = true
HellBoxPlay.cfg = { custom = true, follow = true, events = { emp = true, split = true }, env = "", cond = "" }
HellBoxPlay.off = false
CustomModifiersMod.mods.test_mixed_key = 42
CustomModifiersMod.apply_cards("HBC1|cm_1^测试^说明^")
local applied_enemy = nil
EnemyParamsMod = {
	apply = function(cmd)
		applied_enemy = cmd
		return "ok"
	end,
}
HellBoxDataLive.params_cmd = nil
HellBoxHostLoadout.file_rule = { perk = "perk_cardio", s = {} }
HellBoxHostLoadout.frozen = { state = mix_state, rule = { perk = "perk_cardio", s = {} }, draws = { [0] = { perk = "x" } } }

-- 内存模拟 data-live.txt / host-loadout.txt / play.txt（不碰磁盘）
local orig_getenv = os.getenv
local orig_io_open = io.open
local fake_dl_text = "HBDATA1\nseq=99\nparams=common=health*2\nmods=test_mixed_key=42\ncmod_cards=HBC1|cm_1^测试^说明^\n"
local fake_lo_text = "HBLO1\non=1\nperk=perk_cardio\n"
local fake_play_text = "HBPLAY1\ncustom=1\nevent=emp,split\n"
os.getenv = function(k)
	if k == "APPDATA" then return "MEM_FAKE_APPDATA" end
	return orig_getenv(k)
end
io.open = function(path, mode)
	if type(path) == "string" and path:find("MEM_FAKE_APPDATA", 1, true) then
		if mode == "rb" then
			local txt = nil
			if path:find("data-live.txt", 1, true) then txt = fake_dl_text
			elseif path:find("host-loadout.txt", 1, true) then txt = fake_lo_text
			elseif path:find("play.txt", 1, true) then txt = fake_play_text
			end
			if txt then
				return {
					read = function() return txt end,
					close = function() return true end,
				}
			end
		end
		return nil
	end
	return orig_io_open(path, mode)
end
HellBoxHostLoadout.file_text = nil
HellBoxPlay.text = nil

-- 先在无普通玩家时跑一次：全部生效
mix_state.players = { mk_player("me_peer_000001", true) }
SIM_TIME = 400.0
WorldManager.update(WorldManager, 2.0)
check(HellBoxRoomGate.mixed() == false, "M11 pre: not mixed")
check(CustomModifiersMod.param("test_mixed_key", 0) == 42, "M11 pre: cmod active")
check(applied_enemy == "common=health*2", "M11 pre: data_live applied enemy params, got " .. tostring(applied_enemy))
check(HellBoxPlay.off == false and SteamLobby.data("LOB_LINK", "hellbox_play"):sub(1, 3) == "1|1",
	"M11 pre: hellbox_play active and published, got " .. tostring(SteamLobby.data("LOB_LINK", "hellbox_play")))
check(HellBoxHostLoadout.rule ~= nil and HellBoxHostLoadout.rule.perk == "perk_cardio", "M11 pre: host_loadout locks slots")
check(HellBoxCameraLink.read_settings() == 7, "M11 pre: host split_on -> camera_link mask 7")

-- 房里加入原版玩家（直接设成员数据 hb_alive=0 模拟普通玩家在房）-> 全部暂停/还原
HellBoxHostLoadout.frozen = { state = mix_state, rule = { perk = "perk_cardio", s = {} }, draws = { [0] = { perk = "x" } } }
set_peer_member("LOB_LINK", "p_van_link", "hb_alive", "0")
mix_state.players = { mk_player("me_peer_000001", true), mk_player("p_van_link", false) }
SIM_TIME = 402.0
WorldManager.update(WorldManager, 2.0)
check(HellBoxRoomGate.mixed() == true, "M11 mixed: mixed() == true")
check(CustomModifiersMod.param("test_mixed_key", 0) == 0, "M11 mixed: cmod is_off -> returns default")
check(applied_enemy == "reset", "M11 mixed: data_live resets enemy params, got " .. tostring(applied_enemy))
check(HellBoxPlay.off == true and HellBoxPlay.blocked == true, "M11 mixed: HellBoxPlay.off/blocked == true")
check(SteamLobby.data("LOB_LINK", "hellbox_play") == "1|0|||",
	"M11 mixed: hellbox_play publishes 1|0|||, got " .. tostring(SteamLobby.data("LOB_LINK", "hellbox_play")))
check(SteamLobby.data("LOB_LINK", "hellbox_cmod_cards") == "", "M11 mixed: hellbox_cmod_cards cleared")
check(HellBoxHostLoadout.rule == nil and (HellBoxHostLoadout.frozen == nil or HellBoxHostLoadout.frozen.rule == nil),
	"M11 mixed: host_loadout clears rule and frozen.rule")
check(SteamLobby.data("LOB_LINK", "hellbox_lo") == " ", "M11 mixed: host_loadout publishes empty rule")
check(HellBoxCameraLink.read_settings() == 0, "M11 mixed: host camera_link returns 0")

-- 普通玩家离开 -> 全部恢复
mix_state.players = { mk_player("me_peer_000001", true) }
SIM_TIME = 404.0
WorldManager.update(WorldManager, 2.0)
check(HellBoxRoomGate.mixed() == false, "M11 recover: mixed() == false")
check(CustomModifiersMod.param("test_mixed_key", 0) == 42, "M11 recover: cmod restored")
check(applied_enemy == "common=health*2", "M11 recover: data_live re-applied enemy params, got " .. tostring(applied_enemy))
check(HellBoxPlay.off == false and HellBoxPlay.blocked == false, "M11 recover: HellBoxPlay.off/blocked == false")
check(SteamLobby.data("LOB_LINK", "hellbox_play"):sub(1, 3) == "1|1",
	"M11 recover: hellbox_play republishes active play, got " .. tostring(SteamLobby.data("LOB_LINK", "hellbox_play")))
check(HellBoxHostLoadout.rule ~= nil and HellBoxHostLoadout.rule.perk == "perk_cardio",
	"M11 recover: host_loadout rule restored")
check(HellBoxCameraLink.read_settings() == 7, "M11 recover: host camera_link mask 7 restored")

os.getenv = orig_getenv
io.open = orig_io_open
HellBoxDataLive.params_cmd = nil
HellBoxDataLive.mods_cmd = nil
CustomModifiersMod.mods.test_mixed_key = nil

-- M12：camera_link 客机规则复核（vanilla / hellbox_off / camera -> 0；hellbox + split -> 7）
-- vanilla 房间
NetworkGlobal.lobby = make_lobby("LOB_CAM_VAN", false, "host_v")
HellBoxPlay.cfg = { custom = true, follow = true, events = { split = true }, env = "", cond = "" }
SIM_TIME = 410.0
HellBoxFollow.refresh()
HellBoxPlay.refresh_role("menu", {})
check(HellBoxRoomGate.room_kind() == "vanilla" and HellBoxCameraLink.read_settings() == 0,
	"M12a: guest in vanilla room -> camera_link 0")
-- hellbox_off 房间
SteamLobby.set_data("LOB_CAM_OFF", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=1;hb_on=0")
NetworkGlobal.lobby = make_lobby("LOB_CAM_OFF", false, "host_off")
SIM_TIME = 412.0
HellBoxFollow.refresh()
HellBoxPlay.refresh_role("menu", {})
check(HellBoxRoomGate.room_kind() == "hellbox_off" and HellBoxCameraLink.read_settings() == 0,
	"M12b: guest in hellbox_off room -> camera_link 0")
-- hellbox 房间 + 房主开分头行动 -> 7
SteamLobby.set_data("LOB_CAM_HB", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=1;hb_on=1")
SteamLobby.set_data("LOB_CAM_HB", "hellbox_play", "1|1||split|")
NetworkGlobal.lobby = make_lobby("LOB_CAM_HB", false, "host_hb")
SIM_TIME = 414.0
HellBoxFollow.refresh()
HellBoxPlay.refresh_role("menu", {})
check(HellBoxRoomGate.room_kind() == "hellbox" and HellBoxCameraLink.read_settings() == 7,
	"M12c: guest in hellbox room with host split=1 -> camera_link 7, got " .. tostring(HellBoxCameraLink.read_settings()))

-- ============================================================================
-- 批次 2：房间分享码分片同步（<=1800 单键、2 片、4 片、超 4 片全空、客机拼接、缺片/错片数、老房主单键）
-- ============================================================================
do
	HellBoxAlive._on = true
	HellBoxPlay.off = false
	HellBoxPlay.cfg = { custom = true, follow = true, events = {}, env = "", cond = "" }

	-- S1：<= 1800 单键（与原版完全一致，分片键全空）
	local code_1800 = "H1" .. string.rep("A", 1798)
	CustomModifiersMod.sync_code = code_1800
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_1", true)
	SIM_TIME = 500.0
	HellBoxPlay.refresh_role("menu", {})
	check(SteamLobby.data("LOB_CHUNK_1", "hellbox_cmod_code") == code_1800, "S1: <=1800 uses single hellbox_cmod_code")
	check(SteamLobby.data("LOB_CHUNK_1", "hellbox_cmod_code_n") == ""
		and SteamLobby.data("LOB_CHUNK_1", "hellbox_cmod_code_1") == ""
		and SteamLobby.data("LOB_CHUNK_1", "hellbox_cmod_code_2") == ""
		and SteamLobby.data("LOB_CHUNK_1", "hellbox_cmod_code_3") == ""
		and SteamLobby.data("LOB_CHUNK_1", "hellbox_cmod_code_4") == "",
		"S1: <=1800 leaves chunk keys empty")
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_1", false, "host_c1")
	HellBoxPlay.refresh_role("menu", {})
	check(HellBoxPlay.host_cmod_code == code_1800, "S1: guest reads single key <=1800")

	-- S2：2 片（2500 字符 -> 单键空，_n="2"，_1=1800，_2=700，_3/_4 空）
	local code_2500 = "H1" .. string.rep("B", 1798) .. string.rep("C", 700)
	CustomModifiersMod.sync_code = code_2500
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_2", true)
	SIM_TIME = 505.0
	HellBoxPlay.refresh_role("menu", {})
	check(SteamLobby.data("LOB_CHUNK_2", "hellbox_cmod_code") == "", "S2: 2-chunk clears single key for old-guest fallback")
	check(SteamLobby.data("LOB_CHUNK_2", "hellbox_cmod_code_n") == "2", "S2: _n == '2'")
	check(#SteamLobby.data("LOB_CHUNK_2", "hellbox_cmod_code_1") == 1800
		and #SteamLobby.data("LOB_CHUNK_2", "hellbox_cmod_code_2") == 700
		and SteamLobby.data("LOB_CHUNK_2", "hellbox_cmod_code_3") == ""
		and SteamLobby.data("LOB_CHUNK_2", "hellbox_cmod_code_4") == "",
		"S2: 2-chunk lengths 1800/700/0/0")
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_2", false, "host_c2")
	HellBoxPlay.refresh_role("menu", {})
	check(HellBoxPlay.host_cmod_code == code_2500, "S2: guest reassembles 2-chunk code identically")

	-- S3：4 片满载（7200 字符 -> _n="4"，4 片各 1800）+ 分片内容变动立即重发（30s 内）
	local code_7200 = "H1" .. string.rep("1", 1798) .. string.rep("2", 1800) .. string.rep("3", 1800) .. string.rep("4", 1800)
	CustomModifiersMod.sync_code = code_7200
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_4", true)
	SIM_TIME = 510.0
	HellBoxPlay.refresh_role("menu", {})
	check(SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code") == ""
		and SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_n") == "4"
		and #SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_1") == 1800
		and #SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_4") == 1800,
		"S3: 4-chunk 7200 publishes _n='4' and 4x1800")
	-- 30 秒内改第 4 片内容必须触发重发
	local code_7200_b = "H1" .. string.rep("1", 1798) .. string.rep("2", 1800) .. string.rep("3", 1800) .. string.rep("9", 1800)
	CustomModifiersMod.sync_code = code_7200_b
	SIM_TIME = 512.0
	HellBoxPlay.refresh_role("menu", {})
	check(SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_4") == string.rep("9", 1800),
		"S3b: chunk change republishes immediately within 30s window")
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_4", false, "host_c4")
	HellBoxPlay.refresh_role("menu", {})
	check(HellBoxPlay.host_cmod_code == code_7200_b, "S3: guest reassembles 4-chunk code identically")

	-- S4：超过 4 片（7201 字符）-> 单键与所有分片键全空
	local code_7201 = "H1" .. string.rep("X", 7199)
	CustomModifiersMod.sync_code = code_7201
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_4", true)
	SIM_TIME = 515.0
	HellBoxPlay.refresh_role("menu", {})
	check(SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code") == ""
		and SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_n") == ""
		and SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_1") == ""
		and SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_2") == ""
		and SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_3") == ""
		and SteamLobby.data("LOB_CHUNK_4", "hellbox_cmod_code_4") == "",
		"S4: >7200 clears single key and all chunk keys")
	NetworkGlobal.lobby = make_lobby("LOB_CHUNK_4", false, "host_c4")
	HellBoxPlay.refresh_role("menu", {})
	check(HellBoxPlay.host_cmod_code == "", "S4: guest sees empty code when host exceeds 4 chunks")

	-- S5：异常分片（片数不对 1 / 5 / 非数字，或缺片）-> 客机当空
	for _, bad_n in ipairs({ "1", "5", "abc", "2.5" }) do
		local lid = "LOB_BAD_N_" .. bad_n
		SteamLobby.set_data(lid, "hellbox_cmod_code", "")
		SteamLobby.set_data(lid, "hellbox_cmod_code_n", bad_n)
		SteamLobby.set_data(lid, "hellbox_cmod_code_1", "H1aaa")
		SteamLobby.set_data(lid, "hellbox_cmod_code_2", "bbb")
		NetworkGlobal.lobby = make_lobby(lid, false, "host_bad")
		HellBoxPlay.refresh_role("menu", {})
		check(HellBoxPlay.host_cmod_code == "", "S5: invalid _n=" .. bad_n .. " yields empty")
	end
	SteamLobby.set_data("LOB_MISS_SEG", "hellbox_cmod_code", "")
	SteamLobby.set_data("LOB_MISS_SEG", "hellbox_cmod_code_n", "3")
	SteamLobby.set_data("LOB_MISS_SEG", "hellbox_cmod_code_1", "H1part1")
	SteamLobby.set_data("LOB_MISS_SEG", "hellbox_cmod_code_2", "part2")
	SteamLobby.set_data("LOB_MISS_SEG", "hellbox_cmod_code_3", "")
	NetworkGlobal.lobby = make_lobby("LOB_MISS_SEG", false, "host_miss")
	HellBoxPlay.refresh_role("menu", {})
	check(HellBoxPlay.host_cmod_code == "", "S5: missing chunk 3 of 3 yields empty")

	-- S6：老版本房主只有单键（完全没有 _n / _1.._4）-> 新客机照常读
	SteamLobby.set_data("LOB_OLD_HOST", "hellbox_cmod_code", "H1legacySingleCode")
	NetworkGlobal.lobby = make_lobby("LOB_OLD_HOST", false, "host_old")
	HellBoxPlay.refresh_role("menu", {})
	check(HellBoxPlay.host_cmod_code == "H1legacySingleCode", "S6: old host single key read cleanly by new guest")

	CustomModifiersMod.sync_code = ""
end

-- ============================================================================
-- 批次 0c：整局锁定（普通玩家中途走了这一局也不恢复；回飞船再看）+ 中途换房主时玩法持续到这一局结束
-- ============================================================================
do
	HellBoxAlive._on = true
	HellBoxNetPlayState.active = false
	HellBoxDataLive.raw = {}
	local SM = {
		current_state_name = "menu",
		state = { players = {} },
	}
	SM.get_current_state_name = function() return SM.current_state_name end
	SM.get_current_state = function() return SM.state end
	Boot.state_machine = SM
	local function go(name, players)
		SM.current_state_name = name
		if players ~= nil then
			SM.state = { players = players }
		end
	end
	local ME = "me_peer_000001"

	-- R1：房主，开局干净，中途来了原版玩家又走了 -> 这一局一直按原版；结算画面也还锁着；回飞船恢复
	NetworkGlobal.lobby = make_lobby("LOB_R1", true)
	go("menu", { mk_player(ME, true) })
	SIM_TIME = 600.0
	check(HellBoxRoomGate.mixed() == false, "R1 ship: not mixed")
	go("game", { mk_player(ME, true) })
	SIM_TIME = 601.5
	check(HellBoxRoomGate.mixed() == false, "R1 game start clean: not mixed")
	check(type(HellBoxRoomGate.round) == "table", "R1: round record created in game")
	set_peer_member("LOB_R1", "p_r1_van", "hb_alive", "0")
	SM.state.players = { mk_player(ME, true), mk_player("p_r1_van", false) }
	SIM_TIME = 603.0
	check(HellBoxRoomGate.mixed() == true and HellBoxRoomGate.mixed_round() == false, "R1: vanilla joins mid-round -> mixed (live)")
	SM.state.players = { mk_player(ME, true) }
	SIM_TIME = 604.5
	check(HellBoxRoomGate.mixed() == true, "R1: vanilla left mid-round -> still mixed (round lock)")
	check(HellBoxRoomGate.mixed_round() == true and HellBoxRoomGate.mixed_live == false, "R1: mixed_round() true, live false")
	check(HellBoxRoomGate.play_blocked() == true, "R1: play_blocked stays true for the round")
	check(#HellBoxRoomGate.plain_peers() == 0, "R1: plain_peers empty (nobody vanilla right now)")
	HellBoxRoomGate.publish_lock()
	check(SteamLobby.data("LOB_R1", "hb_lock") == "1", "R1: host publishes hb_lock=1 while locked")
	SIM_TIME = 615.0
	check(HellBoxRoomGate.mixed() == true, "R1: still locked 10s later")
	go("mission_end", nil)
	SIM_TIME = 616.5
	check(HellBoxRoomGate.mixed() == true, "R1: results screen (mission_end) still locked")
	go("transition", nil)
	SIM_TIME = 618.0
	check(HellBoxRoomGate.mixed() == true, "R1: transition still locked")
	go("menu", { mk_player(ME, true) })
	SIM_TIME = 619.5
	check(HellBoxRoomGate.mixed() == false and HellBoxRoomGate.round == nil, "R1: back on ship -> lock released, not mixed")
	HellBoxRoomGate.publish_lock()
	check(SteamLobby.data("LOB_R1", "hb_lock") == "0", "R1: host publishes hb_lock=0 after release")

	-- R2：房主带着原版玩家出发（飞船上就有），进关卡前他刚好走了 -> 这一局按原版到底
	NetworkGlobal.lobby = make_lobby("LOB_R2", true)
	set_peer_member("LOB_R2", "p_r2_van", "hb_alive", "0")
	go("menu", { mk_player(ME, true), mk_player("p_r2_van", false) })
	SIM_TIME = 630.0
	check(HellBoxRoomGate.mixed() == true, "R2 ship: vanilla on ship -> mixed")
	go("game", { mk_player(ME, true) })
	SIM_TIME = 631.5
	check(HellBoxRoomGate.mixed() == true and HellBoxRoomGate.mixed_round() == true, "R2: started with vanilla -> whole round locked even after he left")
	SIM_TIME = 640.0
	check(HellBoxRoomGate.mixed() == true, "R2: still locked later in the round")
	go("menu", { mk_player(ME, true) })
	SIM_TIME = 641.5
	check(HellBoxRoomGate.mixed() == false, "R2: ship -> released")

	-- R3：飞船上原版玩家来了又走（不在一局里）-> 照旧约 1 秒跟着变
	NetworkGlobal.lobby = make_lobby("LOB_R3", true)
	set_peer_member("LOB_R3", "p_r3_van", "hb_alive", "0")
	go("menu", { mk_player(ME, true), mk_player("p_r3_van", false) })
	SIM_TIME = 650.0
	check(HellBoxRoomGate.mixed() == true, "R3 ship: vanilla present")
	SM.state.players = { mk_player(ME, true) }
	SIM_TIME = 651.5
	check(HellBoxRoomGate.mixed() == false, "R3 ship: vanilla left -> recovers within ~1s (no round lock on ship)")

	-- R4：局域网，这一局是 HellBox 房间（没锁），中途换房主到我 -> 房里原有的人都当 HellBox，10 秒后也不当原版
	LanLobby = {
		set_data = SteamLobby.set_data,
		data = SteamLobby.data,
	}
	local lan = make_lobby("LOB_R4_LAN", false, "old_host_r4")
	lan.backend_type = "LAN"
	SteamLobby.set_data("LOB_R4_LAN", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=1")
	SteamLobby.set_data("LOB_R4_LAN", "hb_lock", "0")
	NetworkGlobal.lobby = lan
	go("menu", { mk_player(ME, true), mk_player("old_host_r4", false), mk_player("p_r4_a", false), mk_player("p_r4_b", false) })
	SIM_TIME = 660.0
	check(HellBoxRoomGate.room_kind() == "hellbox", "R4 pre: LAN guest in HellBox room")
	go("game", { mk_player(ME, true), mk_player("old_host_r4", false), mk_player("p_r4_a", false), mk_player("p_r4_b", false) })
	SIM_TIME = 661.5
	check(HellBoxRoomGate.room_kind() == "hellbox" and HellBoxRoomGate.mixed() == false, "R4 game: guest, open round")
	-- 老房主掉线，我成了新房主
	lan._host = true
	lan._host_peer = ME
	SM.state.players = { mk_player(ME, true), mk_player("p_r4_a", false), mk_player("p_r4_b", false) }
	SIM_TIME = 663.0
	check(HellBoxRoomGate.mixed() == false, "R4: migrated to me -> not mixed right away")
	check(HellBoxRoomGate.join_hb["p_r4_a"] == true and HellBoxRoomGate.join_hb["p_r4_b"] == true,
		"R4: existing peers recorded as HellBox (join_hb) after migration")
	SIM_TIME = 676.0
	check(HellBoxRoomGate.mixed() == false, "R4: 13s after migration LAN peers are still HellBox (no 10s vanilla fallback)")
	-- 换房主之后真来了原版玩家（进房请求记成非 HellBox）-> 照样停，并整局锁定
	HellBoxRoomGate.join_hb["p_r4_van"] = false
	SM.state.players = { mk_player(ME, true), mk_player("p_r4_a", false), mk_player("p_r4_b", false), mk_player("p_r4_van", false) }
	SIM_TIME = 677.5
	check(HellBoxRoomGate.mixed() == true, "R4: real vanilla joining after migration still blocks")
	SM.state.players = { mk_player(ME, true), mk_player("p_r4_a", false), mk_player("p_r4_b", false) }
	SIM_TIME = 679.0
	check(HellBoxRoomGate.mixed() == true and HellBoxRoomGate.mixed_round() == true, "R4: ...and stays locked after he leaves")
	go("menu", { mk_player(ME, true), mk_player("p_r4_a", false), mk_player("p_r4_b", false) })
	SIM_TIME = 680.5
	check(HellBoxRoomGate.mixed() == false and HellBoxRoomGate.round == nil, "R4: ship clears round and lock")
	SIM_TIME = 695.0
	check(HellBoxRoomGate.mixed() == false, "R4: on ship later, peers from before migration still HellBox (not vanilla after 10s)")

	-- R4b：局域网，在飞船上换房主到我（不在一局里），换之前是 HellBox 房间 -> 同样把原有的人当 HellBox
	local lan2 = make_lobby("LOB_R4B_LAN", false, "old_host_r4b")
	lan2.backend_type = "LAN"
	SteamLobby.set_data("LOB_R4B_LAN", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=1")
	SteamLobby.set_data("LOB_R4B_LAN", "hb_lock", "0")
	NetworkGlobal.lobby = lan2
	go("menu", { mk_player(ME, true), mk_player("old_host_r4b", false), mk_player("p_r4b_a", false) })
	SIM_TIME = 697.0
	check(HellBoxRoomGate.room_kind() == "hellbox", "R4b pre: LAN guest in HellBox room on ship")
	lan2._host = true
	lan2._host_peer = ME
	SM.state.players = { mk_player(ME, true), mk_player("p_r4b_a", false) }
	SIM_TIME = 698.5
	check(HellBoxRoomGate.mixed() == false, "R4b: ship migration to me -> not mixed")
	SIM_TIME = 712.0
	check(HellBoxRoomGate.mixed() == false and HellBoxRoomGate.join_hb["p_r4b_a"] == true, "R4b: still HellBox after 10s")

	-- R5：Steam，客机，这一局是 HellBox 房间；中途换成别人当房主、新房主的数据暂时读不到 -> 这一局仍当 HellBox 房间
	SteamLobby.set_data("LOB_R5", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=1")
	SteamLobby.set_data("LOB_R5", "hb_lock", "0")
	local l5 = make_lobby("LOB_R5", false, "old_host_r5")
	NetworkGlobal.lobby = l5
	go("game", { mk_player(ME, true), mk_player("old_host_r5", false), mk_player("new_host_r5", false) })
	SIM_TIME = 690.0
	check(HellBoxRoomGate.room_kind() == "hellbox" and HellBoxRoomGate.plain_guest() == false, "R5 pre: guest in HellBox round")
	l5._host_peer = "new_host_r5"
	SteamLobby.set_data("LOB_R5", "hellbox_follow", "")
	SM.state.players = { mk_player(ME, true), mk_player("new_host_r5", false) }
	SIM_TIME = 691.5
	check(HellBoxRoomGate.room_kind() == "hellbox" and HellBoxRoomGate.plain_guest() == false,
		"R5: after migration with no HellBox data yet -> still HellBox room (hold), got " .. tostring(HellBoxRoomGate.room_kind()))
	check(HellBoxRoomGate.round.hold == true, "R5: hold flag set")
	-- 新房主明确发「HellBox 关着」-> 照常按普通房间
	SteamLobby.set_data("LOB_R5", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=0")
	SIM_TIME = 693.0
	check(HellBoxRoomGate.room_kind() == "hellbox_off" and HellBoxRoomGate.plain_guest() == true, "R5: new host says HellBox off -> plain room")
	SteamLobby.set_data("LOB_R5", "hellbox_follow", "")
	SIM_TIME = 694.5
	check(HellBoxRoomGate.room_kind() == "hellbox", "R5: data gone again -> held as HellBox for the rest of the round")
	go("menu", nil)
	SIM_TIME = 696.0
	check(HellBoxRoomGate.room_kind() == "vanilla" and HellBoxRoomGate.plain_guest() == true, "R5: back on ship -> judged by real data again (vanilla)")

	-- R6：开局时就是普通房间（原版房主）；中途换房主（新房主也读不到）-> 这一局照旧按原版，不 hold
	local l6 = make_lobby("LOB_R6", false, "old_host_r6")
	NetworkGlobal.lobby = l6
	go("game", { mk_player(ME, true), mk_player("old_host_r6", false), mk_player("new_host_r6", false) })
	SIM_TIME = 700.0
	check(HellBoxRoomGate.room_kind() == "vanilla", "R6 pre: vanilla room round")
	l6._host_peer = "new_host_r6"
	SIM_TIME = 701.5
	check(HellBoxRoomGate.room_kind() == "vanilla" and HellBoxRoomGate.plain_guest() == true and HellBoxRoomGate.round.hold == false,
		"R6: plain round stays plain after migration")

	-- R7：客机，这一局房主已经锁成原版（hb_lock=1，房间仍是 HellBox）；中途换房主到我 -> 这一局继续按原版
	SteamLobby.set_data("LOB_R7", "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=1")
	SteamLobby.set_data("LOB_R7", "hb_lock", "1")
	local l7 = make_lobby("LOB_R7", false, "old_host_r7")
	NetworkGlobal.lobby = l7
	go("game", { mk_player(ME, true), mk_player("old_host_r7", false), mk_player("p_r7_a", false) })
	SIM_TIME = 710.0
	check(HellBoxRoomGate.room_kind() == "hellbox" and HellBoxRoomGate.track.host_lock == true, "R7 pre: guest sees host lock")
	l7._host = true
	l7._host_peer = ME
	SteamLobby.set_data("LOB_R7", "hb_lock", "") -- 换房主时老房主的房间数据没了（局域网可能这样）
	SM.state.players = { mk_player(ME, true), mk_player("p_r7_a", false) }
	SIM_TIME = 711.5
	check(HellBoxRoomGate.mixed() == true and HellBoxRoomGate.mixed_round() == true, "R7: migrated to me, round was locked -> stays locked")
	go("menu", { mk_player(ME, true), mk_player("p_r7_a", false) })
	SIM_TIME = 713.0
	check(HellBoxRoomGate.mixed() == false, "R7: ship -> released (p_r7_a unknown < 10s)")

	-- R8：本机 HellBox 关着时锁不生效（mixed=false，由「HellBox 关着」那条规则管）
	NetworkGlobal.lobby = make_lobby("LOB_R8", true)
	set_peer_member("LOB_R8", "p_r8_van", "hb_alive", "0")
	go("game", { mk_player(ME, true), mk_player("p_r8_van", false) })
	SIM_TIME = 720.0
	check(HellBoxRoomGate.mixed() == true, "R8 pre: locked with vanilla")
	HellBoxAlive._on = false
	SIM_TIME = 721.5
	check(HellBoxRoomGate.mixed() == false, "R8: local HellBox off -> mixed false")
	HellBoxAlive._on = true
	SM.state.players = { mk_player(ME, true) }
	SIM_TIME = 723.0
	check(HellBoxRoomGate.mixed() == true, "R8: HellBox back on in same round -> still locked")
	go("menu", { mk_player(ME, true) })
	SIM_TIME = 724.5
	check(HellBoxRoomGate.mixed() == false, "R8: ship -> released")

	-- R9：不回飞船直接开下一关（新的关卡 state）-> 下一局重新按房里实际情况判断
	NetworkGlobal.lobby = make_lobby("LOB_R9", true)
	set_peer_member("LOB_R9", "p_r9_van", "hb_alive", "0")
	go("game", { mk_player(ME, true), mk_player("p_r9_van", false) })
	SIM_TIME = 740.0
	check(HellBoxRoomGate.mixed() == true, "R9 pre: round 1 has vanilla")
	SM.state.players = { mk_player(ME, true) }
	SIM_TIME = 741.5
	check(HellBoxRoomGate.mixed() == true, "R9: round 1 stays locked")
	go("game", { mk_player(ME, true) })
	SIM_TIME = 743.0
	check(HellBoxRoomGate.mixed() == false, "R9: new level state without vanilla -> next round not locked")

	LanLobby = nil
	NetworkGlobal.lobby = nil
	SIM_TIME = 730.0
	HellBoxRoomGate.mixed()
end

-- ============================================================================
-- 批次 0d：HellBox 朋友中途关 HellBox / 闪退不触发整局锁定；中途换房主这一局沿用老房主的配置（数据 / 修正参数 / 跟随项 / 玩法）
-- ============================================================================
do
	HellBoxAlive._on = true
	HellBoxNetPlayState.active = false
	HellBoxDataLive.raw = {}
	local SM = { current_state_name = "menu", state = { players = {} } }
	SM.get_current_state_name = function() return SM.current_state_name end
	SM.get_current_state = function() return SM.state end
	Boot.state_machine = SM
	local function go(name, players)
		SM.current_state_name = name
		if players ~= nil then
			SM.state = { players = players }
		end
	end
	local ME = "me_peer_000001"

	-- D1：开局时开着 HellBox 的朋友，中途关掉 / 闪退（hb_alive 变 0）-> 这一局不算普通玩家、不整局锁定；回飞船算
	NetworkGlobal.lobby = make_lobby("LOB_D1", true)
	set_peer_member("LOB_D1", "p_d1", "hb_alive", "1")
	go("menu", { mk_player(ME, true), mk_player("p_d1", false) })
	SIM_TIME = 800.0
	check(HellBoxRoomGate.mixed() == false, "D1 ship: HellBox friend -> not mixed")
	go("game", { mk_player(ME, true), mk_player("p_d1", false) })
	SIM_TIME = 801.5
	check(HellBoxRoomGate.mixed() == false and HellBoxRoomGate.round.hb_seen["p_d1"] == true, "D1: round start seeds hb_seen from ship")
	set_peer_member("LOB_D1", "p_d1", "hb_alive", "0")
	SIM_TIME = 803.0
	check(HellBoxRoomGate.mixed() == false, "D1: friend closes HellBox mid-round -> still not mixed")
	check(HellBoxRoomGate.round.mixed_lock ~= true and HellBoxRoomGate.play_blocked() == false, "D1: no whole-round lock, play not blocked")
	local dhx = HellBoxRoomGate.hex_room()
	HellBoxDataLive.raw = { params = "common=health*2" }
	dhx = HellBoxRoomGate.hex_room()
	check(dhx == true, "D1: room still counts as HellBox room (keeps gating new vanilla joiners)")
	HellBoxDataLive.raw = {}
	SIM_TIME = 820.0
	check(HellBoxRoomGate.mixed() == false, "D1: 20s later still not mixed")
	go("mission_end", nil)
	SIM_TIME = 821.5
	check(HellBoxRoomGate.mixed() == false, "D1: results screen still not mixed")
	go("menu", { mk_player(ME, true), mk_player("p_d1", false) })
	SIM_TIME = 823.0
	check(HellBoxRoomGate.mixed() == true and HellBoxRoomGate.mixed_live == true, "D1: back on ship -> friend with HellBox off counts as plain now")
	set_peer_member("LOB_D1", "p_d1", "hb_alive", "1")
	SIM_TIME = 824.5
	check(HellBoxRoomGate.mixed() == false, "D1: friend reopens HellBox on ship -> recovers")

	-- D2：同一局里真来了原版玩家 -> 照样停并整局锁定（latch 只放过确认过的 HellBox 玩家）
	go("game", { mk_player(ME, true), mk_player("p_d1", false) })
	SIM_TIME = 826.0
	check(HellBoxRoomGate.mixed() == false, "D2 pre: new round clean")
	set_peer_member("LOB_D1", "p_d2_van", "hb_alive", "0")
	SM.state.players = { mk_player(ME, true), mk_player("p_d1", false), mk_player("p_d2_van", false) }
	SIM_TIME = 827.5
	check(HellBoxRoomGate.mixed() == true and HellBoxRoomGate.round.mixed_lock == true, "D2: real vanilla mid-round still locks")
	go("menu", { mk_player(ME, true), mk_player("p_d1", false) })
	SIM_TIME = 829.0
	check(HellBoxRoomGate.mixed() == false, "D2: ship -> released")

	-- D3：中途进来的人带 HellBox 记号（局域网无成员数据），之后又在 Steam 写了 0 -> 这一局仍算 HellBox
	NetworkGlobal.lobby = make_lobby("LOB_D3", true)
	go("game", { mk_player(ME, true) })
	SIM_TIME = 830.0
	HellBoxRoomGate.mixed()
	StateMenu.rpc_on_join_request(fake_menu, "p_d3", "gh", "eh|hbx", "np_d3", 1)
	SM.state.players = { mk_player(ME, true), mk_player("p_d3", false) }
	SIM_TIME = 831.5
	check(HellBoxRoomGate.mixed() == false, "D3: mid-round joiner with |hbx -> HellBox")
	set_peer_member("LOB_D3", "p_d3", "hb_alive", "0")
	SIM_TIME = 833.0
	check(HellBoxRoomGate.mixed() == false, "D3: he closes HellBox later this round -> still not plain")

	-- D4：只靠「刚来 10 秒内不知道」放行的人不算确认过：10 秒后照旧算普通玩家
	NetworkGlobal.lobby = make_lobby("LOB_D4", true)
	go("game", { mk_player(ME, true) })
	SIM_TIME = 840.0
	HellBoxRoomGate.mixed()
	SM.state.players = { mk_player(ME, true), mk_player("p_d4_unk", false) }
	SIM_TIME = 841.5
	check(HellBoxRoomGate.mixed() == false, "D4: unknown peer < 10s not plain yet")
	check(HellBoxRoomGate.round.hb_seen["p_d4_unk"] == nil, "D4: unknown peer not latched as HellBox")
	SIM_TIME = 853.0
	check(HellBoxRoomGate.mixed() == true, "D4: unknown peer after 10s -> plain (not covered by latch)")
	go("menu", { mk_player(ME, true) })
	SIM_TIME = 854.5
	HellBoxRoomGate.mixed()

	-- I1～I4：中途换房主到我，这一局沿用老房主的配置
	local orig_getenv = os.getenv
	local orig_io_open = io.open
	local files = {}
	os.getenv = function(k)
		if k == "APPDATA" then return "MEM_FAKE_APPDATA" end
		return orig_getenv(k)
	end
	io.open = function(path, mode)
		if type(path) == "string" and path:find("MEM_FAKE_APPDATA", 1, true) then
			if mode == "rb" then
				for name, txt in pairs(files) do
					if path:sub(-#name - 1) == "/" .. name and txt then
						return { read = function() return txt end, close = function() return true end }
					end
				end
			end
			return nil
		end
		return orig_io_open(path, mode)
	end
	local applied = {}
	EnemyParamsMod = { apply = function(cmd) applied[#applied + 1] = cmd; return "ok" end }
	local function last_applied() return applied[#applied] end
	HellBoxCarryOn = false
	HellBoxOptions.drop = false
	HellBoxOptions.eight_players = false
	HellBoxPlay.text = nil
	HellBoxPlay.cfg = { custom = false, follow = true, events = {}, env = "", cond = "" }
	HellBoxDataLive.params_cmd = nil
	HellBoxDataLive.mods_cmd = nil
	HellBoxDataLive.inherit_data = nil
	HellBoxFollow.inherit_values = nil
	HellBoxPlay.inherit_play = nil

	local code_old = "H1oldHostShareCode"
	local OLD_FOLLOW = "HBF1|carry=1;drop=1;supply=0;dh_hidden=0;eight_players=1;split=1;hb_on=1"
	local function seed_old_host(lid)
		SteamLobby.set_data(lid, "hellbox_follow", OLD_FOLLOW)
		SteamLobby.set_data(lid, "hellbox_play", "1|1||emp,split||60,20,90")
		SteamLobby.set_data(lid, "hellbox_cmod", HellBoxPlay.cmod_hash(code_old))
		SteamLobby.set_data(lid, "hellbox_cmod_code", code_old)
		SteamLobby.set_data(lid, "hb_lock", "0")
	end
	files["play.txt"] = "HBPLAY1\ncustom=0\n"
	-- 客机时 HellBox 照房主分享码写的镜像
	files["data-live.txt"] = "HBDATA1\nseq=5\nparams=common=health*3\nmods=inh_key=7\ncmod_sync=" .. code_old .. "\ncmod_cards=\nguest_mirror=1\n"

	seed_old_host("LOB_I1")
	local l1 = make_lobby("LOB_I1", false, "old_i1")
	NetworkGlobal.lobby = l1
	go("menu", { mk_player(ME, true), mk_player("old_i1", false), mk_player("p_i1_b", false) })
	SIM_TIME = 900.0
	WorldManager.update(WorldManager, 1.0)
	go("game", { mk_player(ME, true), mk_player("old_i1", false), mk_player("p_i1_b", false) })
	SIM_TIME = 901.5
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 903.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.room_kind() == "hellbox" and HellBoxFollow.role == "guest", "I1 pre: guest in HellBox round")
	check(HellBoxDataLive.cmod_match == true, "I1 pre: guest mirror matches host code")
	check(type(HellBoxDataLive.inherit_data) == "table" and HellBoxDataLive.inherit_data.params == "common=health*3",
		"I1 pre: data_live keeps a copy of the host's data while guest")
	check(type(HellBoxFollow.inherit_values) == "table" and HellBoxFollow.inherit_values.carry == true,
		"I1 pre: follow keeps a copy of the host's follow values")
	check(type(HellBoxPlay.inherit_play) == "table" and HellBoxPlay.inherit_play.events.emp == true,
		"I1 pre: play keeps a copy of the host's play config")
	check(HellBoxRoomGate.inherit_round() == false, "I1 pre: not inheriting while guest")

	-- 老房主掉线，我当房主；HellBox 界面马上把 data-live.txt 换回我自己的（我自己的：怪 0.5 倍、没开玩法、不带箱子）
	HellBoxRoomGate.mixed()
	l1._host = true
	l1._host_peer = ME
	SM.state.players = { mk_player(ME, true), mk_player("p_i1_b", false) }
	files["data-live.txt"] = "HBDATA1\nseq=6\nparams=common=health*0.5\nmods=inh_key=1\ncmod_sync=H1mine\ncmod_cards=\n"
	-- 换房主那一下 HellBoxRoomGate 的 1 秒缓存还没过：跟随项刷新时也要马上认出来，不能先发一遍自己的
	SIM_TIME = 903.2
	HellBoxFollow.refresh()
	check(HellBoxFollow.inherit_on == true, "I1: follow notices inheritance immediately (no 1s gap)")
	local pub_f = HellBoxFollow.decode(SteamLobby.data("LOB_I1", "hellbox_follow")) or {}
	check(pub_f.carry == true and pub_f.drop == true and pub_f.split == true and pub_f.eight_players == true and pub_f.hb_on == true,
		"I1: new host publishes the old host's follow values, got " .. tostring(SteamLobby.data("LOB_I1", "hellbox_follow")))
	local cv, cfh = HellBoxFollow.get("carry", false)
	check(cv == true and cfh == true, "I1: new host's own carry follows the old host (true, from_host)")
	check(select(1, HellBoxFollow.get("hb_on", "x")) == "x", "I1: hb_on is not returned as a feature value")
	check(HellBox8P.effective() == true, "I1: 13-player room follows the old host's setting")
	SIM_TIME = 904.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.inherit_round() == true, "I1: inherit_round() true after migration to me")
	check(HellBoxRoomGate.mixed() == false, "I1: not mixed after migration")
	check(HellBoxDataLive.inherit_on == true and last_applied() == "common=health*3",
		"I1: data_live keeps the old host's enemy params (file says 0.5), got " .. tostring(last_applied()))
	check(CustomModifiersMod.param("inh_key", 0) == 7, "I1: modifiers keep the old host's values, got " .. tostring(CustomModifiersMod.param("inh_key", 0)))
	check(SteamLobby.data("LOB_I1", "hellbox_cmod_code") == code_old and SteamLobby.data("LOB_I1", "hellbox_cmod") == HellBoxPlay.cmod_hash(code_old),
		"I1: new host republishes the old share code (other guests stay matched), got " .. tostring(SteamLobby.data("LOB_I1", "hellbox_cmod_code")))
	local pp = SteamLobby.data("LOB_I1", "hellbox_play")
	check(pp:sub(1, 4) == "1|1|" and pp:find("emp", 1, true) and pp:find("split", 1, true) and pp:find("60,20,90", 1, true),
		"I1: new host publishes the old host's play config (events + lights), got " .. tostring(pp))
	check(HellBoxPlay.inherit_on == true, "I1: play inherit flag on")
	SIM_TIME = 920.0
	WorldManager.update(WorldManager, 1.0)
	check(last_applied() == "common=health*3" and SteamLobby.data("LOB_I1", "hellbox_cmod_code") == code_old, "I1: still inherited later in the round")
	go("mission_end", nil)
	SIM_TIME = 921.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.inherit_round() == true and SteamLobby.data("LOB_I1", "hellbox_play"):sub(1, 4) == "1|1|",
		"I1: results screen still on the old host's config")
	-- 回飞船：换成我自己的
	go("menu", { mk_player(ME, true), mk_player("p_i1_b", false) })
	SIM_TIME = 923.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 924.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.inherit_round() == false, "I1 ship: inheritance over")
	check(last_applied() == "common=health*0.5", "I1 ship: data_live switches to my own data, got " .. tostring(last_applied()))
	check(CustomModifiersMod.param("inh_key", 0) == 1, "I1 ship: modifiers switch to mine")
	check(SteamLobby.data("LOB_I1", "hellbox_cmod_code") == "H1mine", "I1 ship: publishes my share code")
	check(SteamLobby.data("LOB_I1", "hellbox_play") == "1|0|||", "I1 ship: publishes my play config (off), got " .. tostring(SteamLobby.data("LOB_I1", "hellbox_play")))
	local pub_f2 = HellBoxFollow.decode(SteamLobby.data("LOB_I1", "hellbox_follow")) or {}
	-- （带箱子上车的本机值由 hellbox_qol 管，这里看和老房主不同的 drop / 13 人房 / 分头行动）
	check(pub_f2.drop == false and pub_f2.eight_players == false and pub_f2.split == false and pub_f2.hb_on == true,
		"I1 ship: publishes my own follow values, got " .. tostring(SteamLobby.data("LOB_I1", "hellbox_follow")))
	local dv, dfh = HellBoxFollow.get("drop", false)
	check(dv == false and dfh == false, "I1 ship: own drop back to mine (not from host)")
	check(HellBoxDataLive.inherit_data == nil and HellBoxFollow.inherit_values == nil and HellBoxPlay.inherit_play == nil,
		"I1 ship: kept copies cleared")
	check(HellBoxRoomGate.mixed() == false, "I1 ship: p_i1_b (from before migration) still HellBox")

	-- I2：这一局房主已经锁成原版（hb_lock=1）时换房主到我 -> 不沿用（这一局照旧按原版）
	seed_old_host("LOB_I2")
	SteamLobby.set_data("LOB_I2", "hb_lock", "1")
	files["data-live.txt"] = "HBDATA1\nseq=7\nparams=common=health*3\ncmod_sync=" .. code_old .. "\nguest_mirror=1\n"
	local l2 = make_lobby("LOB_I2", false, "old_i2")
	NetworkGlobal.lobby = l2
	go("game", { mk_player(ME, true), mk_player("old_i2", false), mk_player("p_i2", false) })
	SIM_TIME = 930.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 931.5
	WorldManager.update(WorldManager, 1.0)
	l2._host = true
	l2._host_peer = ME
	SM.state.players = { mk_player(ME, true), mk_player("p_i2", false) }
	SIM_TIME = 933.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.inherit_round() == false and HellBoxRoomGate.mixed() == true, "I2: locked round -> no inheritance, stays vanilla")
	check(last_applied() == "reset", "I2: data reset (vanilla), got " .. tostring(last_applied()))
	go("menu", { mk_player(ME, true), mk_player("p_i2", false) })
	SIM_TIME = 934.5
	WorldManager.update(WorldManager, 1.0)

	-- I3：飞船上换房主到我 -> 不沿用，马上按我的设置
	seed_old_host("LOB_I3")
	files["data-live.txt"] = "HBDATA1\nseq=8\nparams=common=health*3\ncmod_sync=" .. code_old .. "\nguest_mirror=1\n"
	local l3 = make_lobby("LOB_I3", false, "old_i3")
	NetworkGlobal.lobby = l3
	go("menu", { mk_player(ME, true), mk_player("old_i3", false) })
	SIM_TIME = 940.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 941.5
	WorldManager.update(WorldManager, 1.0)
	l3._host = true
	l3._host_peer = ME
	SM.state.players = { mk_player(ME, true) }
	files["data-live.txt"] = "HBDATA1\nseq=9\nparams=common=health*0.5\ncmod_sync=H1mine\n"
	SIM_TIME = 943.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 944.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.inherit_round() == false and last_applied() == "common=health*0.5", "I3: ship migration -> my own settings right away")
	local pub_f3 = HellBoxFollow.decode(SteamLobby.data("LOB_I3", "hellbox_follow")) or {}
	check(pub_f3.drop == false and pub_f3.eight_players == false and pub_f3.split == false,
		"I3: ship migration publishes my own follow values, got " .. tostring(SteamLobby.data("LOB_I3", "hellbox_follow")))

	-- I4：开局时就是普通房间（原版房主）-> 换房主到我也不沿用（没东西可沿用）
	local l4 = make_lobby("LOB_I4", false, "old_i4")
	NetworkGlobal.lobby = l4
	files["data-live.txt"] = "HBDATA1\nseq=10\nparams=common=health*0.5\ncmod_sync=H1mine\n"
	go("game", { mk_player(ME, true), mk_player("old_i4", false) })
	SIM_TIME = 950.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.room_kind() == "vanilla" and HellBoxDataLive.inherit_data == nil, "I4 pre: vanilla room, nothing kept")
	l4._host = true
	l4._host_peer = ME
	SM.state.players = { mk_player(ME, true) }
	SIM_TIME = 951.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.inherit_round() == false, "I4: no inheritance from a vanilla round")
	go("menu", { mk_player(ME, true) })
	SIM_TIME = 953.0
	WorldManager.update(WorldManager, 1.0)

	-- H1：我是客机，这一局中途换了别人当房主，新房主的数据一时读不到（局域网）-> 数据 / 修正参数 / 跟随项照留着的老房主那份，
	--     不在局中退回原版；新房主发来同一份 -> 照常；回飞船按实际
	seed_old_host("LOB_H1")
	files["data-live.txt"] = "HBDATA1\nseq=11\nparams=common=health*3\nmods=inh_key=7\ncmod_sync=" .. code_old .. "\ncmod_cards=\nguest_mirror=1\n"
	local lh = make_lobby("LOB_H1", false, "old_h1")
	NetworkGlobal.lobby = lh
	go("menu", { mk_player(ME, true), mk_player("old_h1", false), mk_player("new_h1", false) })
	SIM_TIME = 960.0
	WorldManager.update(WorldManager, 1.0)
	go("game", { mk_player(ME, true), mk_player("old_h1", false), mk_player("new_h1", false) })
	SIM_TIME = 961.5
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 963.0
	WorldManager.update(WorldManager, 1.0)
	check(CustomModifiersMod.param("inh_key", 0) == 7 and select(1, HellBoxFollow.get("drop", false)) == true, "H1 pre: guest follows old host")
	lh._host_peer = "new_h1"
	for _, k in ipairs({ "hellbox_follow", "hellbox_play", "hellbox_cmod", "hellbox_cmod_code", "hb_lock" }) do
		SteamLobby.set_data("LOB_H1", k, "")
	end
	SM.state.players = { mk_player(ME, true), mk_player("new_h1", false) }
	SIM_TIME = 964.5
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 966.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.hold_round() == true and HellBoxRoomGate.plain_guest() == false, "H1: hold after host change")
	check(CustomModifiersMod.param("inh_key", 0) == 7, "H1: modifiers keep the old host's values while new host data missing, got " .. tostring(CustomModifiersMod.param("inh_key", 0)))
	local hv, hfh = HellBoxFollow.get("drop", false)
	check(hv == true and hfh == true, "H1: follow keeps the old host's drop while new host data missing")
	-- 新房主（批次 0d）把同一份发出来
	seed_old_host("LOB_H1")
	SIM_TIME = 967.5
	WorldManager.update(WorldManager, 1.0)
	check(CustomModifiersMod.param("inh_key", 0) == 7, "H1: same tick as republish still on the kept copy")
	SIM_TIME = 969.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxDataLive.cmod_match == true and CustomModifiersMod.param("inh_key", 0) == 7, "H1: new host republishes the same -> matched, unchanged")
	go("menu", { mk_player(ME, true), mk_player("new_h1", false) })
	for _, k in ipairs({ "hellbox_follow", "hellbox_play", "hellbox_cmod", "hellbox_cmod_code" }) do
		SteamLobby.set_data("LOB_H1", k, "")
	end
	SIM_TIME = 970.5
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 972.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.hold_round() == false and CustomModifiersMod.param("inh_key", 0) == 0,
		"H1 ship: no hold on ship -> judged by real data (vanilla), got " .. tostring(CustomModifiersMod.param("inh_key", 0)))
	check(select(2, HellBoxFollow.get("drop", false)) == true and select(1, HellBoxFollow.get("drop", false)) == false,
		"H1 ship: plain room -> drop off")

	os.getenv = orig_getenv
	io.open = orig_io_open
	EnemyParamsMod = nil
	HellBoxDataLive.params_cmd = nil
	HellBoxDataLive.mods_cmd = nil
	NetworkGlobal.lobby = nil
	SIM_TIME = 960.0
	HellBoxRoomGate.mixed()
end

-- ============================================================================
-- 批次 5 B 部分（3.1 节）：数据页「怪物属性」客机跟随（EnemyParamsMod.follow 与 pcmd）
-- ============================================================================
do
	local orig_getenv = os.getenv
	local orig_io_open = io.open
	local files = {}
	os.getenv = function(k)
		if k == "APPDATA" then return "MEM_FAKE_APPDATA_B5" end
		return orig_getenv(k)
	end
	io.open = function(path, mode)
		if type(path) == "string" and path:find("MEM_FAKE_APPDATA_B5", 1, true) then
			if mode == "rb" then
				for name, txt in pairs(files) do
					if path:sub(-#name - 1) == "/" .. name and txt then
						return { read = function() return txt end, close = function() return true end }
					end
				end
			end
			return nil
		end
		return orig_io_open(path, mode)
	end

	HellBoxAlive._on = true
	HellBoxNetPlayState.active = false
	HellBoxDataLive.raw = {}
	HellBoxDataLive.params_cmd = nil
	HellBoxDataLive.mods_cmd = nil
	HellBoxDataLive.inherit_data = nil
	HellBoxFollow.inherit_values = nil
	HellBoxPlay.inherit_play = nil
	HellBoxPlay.cfg = { custom = false, follow = true, events = {}, env = "", cond = "" }

	local SM = { current_state_name = "menu", state = { players = {} } }
	SM.get_current_state_name = function() return SM.current_state_name end
	SM.get_current_state = function() return SM.state end
	Boot.state_machine = SM
	local function go(name, players)
		SM.current_state_name = name
		if players ~= nil then
			SM.state = { players = players }
		end
	end
	local ME = "me_peer_000001"

	local ep_cmds = {}
	EnemyParamsMod = {
		follow = false,
		apply = function(cmd)
			ep_cmds[#ep_cmds + 1] = cmd
			return "ok"
		end,
	}
	local function last_ep() return ep_cmds[#ep_cmds] end

	local code_b5 = "H1Batch5HostCode"
	local function seed_b5_host(lid, locked)
		SteamLobby.set_data(lid, "hellbox_follow", "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0;hb_on=1")
		SteamLobby.set_data(lid, "hellbox_play", "1|1||||")
		SteamLobby.set_data(lid, "hellbox_cmod", HellBoxPlay.cmod_hash(code_b5))
		SteamLobby.set_data(lid, "hellbox_cmod_code", code_b5)
		SteamLobby.set_data(lid, "hb_lock", locked and "1" or "0")
	end

	-- E1：客机 + HellBox 房间 + 分享码对上 -> follow=true、params 照房主镜像传
	seed_b5_host("LOB_B5_E1", false)
	local lb1 = make_lobby("LOB_B5_E1", false, "host_b5_1")
	NetworkGlobal.lobby = lb1
	files["data-live.txt"] = "HBDATA1\nseq=1\nparams=common=health_info.health*3\ncmod_sync=" .. code_b5 .. "\n"
	go("game", { mk_player(ME, true), mk_player("host_b5_1", false) })
	SIM_TIME = 1000.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 1001.5
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == true, "B5-E1: matched guest sets EnemyParamsMod.follow == true")
	check(last_ep() == "common=health_info.health*3", "B5-E1: matched guest applies host mirror params, got " .. tostring(last_ep()))

	-- E2：客机分享码对不上 -> follow=false、强制传 reset；再次对上 -> 重新套房主镜像
	files["data-live.txt"] = "HBDATA1\nseq=2\nparams=common=health_info.health*9\ncmod_sync=H1WrongCode\n"
	SIM_TIME = 1003.0
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == false, "B5-E2: mismatched guest sets EnemyParamsMod.follow == false")
	check(last_ep() == "reset", "B5-E2: mismatched guest forces params reset, got " .. tostring(last_ep()))

	files["data-live.txt"] = "HBDATA1\nseq=3\nparams=common=health_info.health*3\ncmod_sync=" .. code_b5 .. "\n"
	SIM_TIME = 1004.5
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == true and last_ep() == "common=health_info.health*3",
		"B5-E2b: re-matched guest re-applies host params, got " .. tostring(last_ep()))

	-- E3：房里有普通玩家（房主视角 mixed -> reset；客机视角房主清 cmod -> follow=false & reset）或本机 HellBox 关 / 普通房间客机 -> reset
	-- E3a 客机：房主因普通玩家进入而停发 cmod/play -> 客机 cmod_match=false -> follow=false & reset
	SteamLobby.set_data("LOB_B5_E1", "hb_lock", "1")
	SteamLobby.set_data("LOB_B5_E1", "hellbox_cmod", "")
	SteamLobby.set_data("LOB_B5_E1", "hellbox_cmod_code", "")
	SteamLobby.set_data("LOB_B5_E1", "hellbox_play", "1|0|||")
	SIM_TIME = 1006.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 1007.5
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == false and last_ep() == "reset",
		"B5-E3a: host paused for vanilla player -> guest follow=false & reset, got " .. tostring(last_ep()))

	-- E3a2 房主：房里有普通玩家（mixed）-> plain=true -> reset
	local lb_h_mix = make_lobby("LOB_B5_HMIX", true)
	NetworkGlobal.lobby = lb_h_mix
	set_peer_member("LOB_B5_HMIX", "p_b5_van", "hb_alive", "0")
	files["data-live.txt"] = "HBDATA1\nseq=4\nparams=common=health_info.health*3\n"
	go("menu", { mk_player(ME, true), mk_player("p_b5_van", false) })
	SIM_TIME = 1008.0
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxRoomGate.mixed() == true and EnemyParamsMod.follow == false and last_ep() == "reset",
		"B5-E3a2: host with vanilla player -> plain=true & params reset, got " .. tostring(last_ep()))

	-- 切回客机干净局再测本机 HellBox 关
	seed_b5_host("LOB_B5_E1", false)
	NetworkGlobal.lobby = lb1
	files["data-live.txt"] = "HBDATA1\nseq=5\nparams=common=health_info.health*3\ncmod_sync=" .. code_b5 .. "\n"
	go("menu", { mk_player(ME, true), mk_player("host_b5_1", false) })
	SIM_TIME = 1009.5
	WorldManager.update(WorldManager, 1.0)
	go("game", { mk_player(ME, true), mk_player("host_b5_1", false) })
	SIM_TIME = 1011.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 1012.5
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == true and last_ep() == "common=health_info.health*3", "B5-E3b pre: recovered in clean round")

	HellBoxAlive._on = false
	SIM_TIME = 1013.5
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == false and last_ep() == "reset",
		"B5-E3c: local HellBox off -> follow=false & reset, got " .. tostring(last_ep()))
	HellBoxAlive._on = true

	-- 普通房间客机 -> follow=false & reset
	local lb_plain = make_lobby("LOB_B5_PLAIN", false, "host_plain")
	NetworkGlobal.lobby = lb_plain
	go("menu", { mk_player(ME, true), mk_player("host_plain", false) })
	SIM_TIME = 1015.0
	WorldManager.update(WorldManager, 1.0)
	go("game", { mk_player(ME, true), mk_player("host_plain", false) })
	SIM_TIME = 1016.5
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == false and last_ep() == "reset",
		"B5-E3d: guest in plain room -> follow=false & reset, got " .. tostring(last_ep()))

	-- E4：换我当房主（inherit）-> 照老房主套；回飞船 -> 按自己的套
	seed_b5_host("LOB_B5_INH", false)
	local lb_inh = make_lobby("LOB_B5_INH", false, "host_b5_old")
	NetworkGlobal.lobby = lb_inh
	files["data-live.txt"] = "HBDATA1\nseq=10\nparams=common=health_info.health*4\ncmod_sync=" .. code_b5 .. "\n"
	go("menu", { mk_player(ME, true), mk_player("host_b5_old", false), mk_player("p_b5_c", false) })
	SIM_TIME = 1020.0
	WorldManager.update(WorldManager, 1.0)
	go("game", { mk_player(ME, true), mk_player("host_b5_old", false), mk_player("p_b5_c", false) })
	SIM_TIME = 1021.5
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 1023.0
	WorldManager.update(WorldManager, 1.0)
	check(EnemyParamsMod.follow == true and last_ep() == "common=health_info.health*4", "B5-E4 pre: guest follows old host *4")

	-- 老房主掉线换我当房主；本地文件换回我自己的 *0.6
	lb_inh._host = true
	lb_inh._host_peer = ME
	SM.state.players = { mk_player(ME, true), mk_player("p_b5_c", false) }
	files["data-live.txt"] = "HBDATA1\nseq=11\nparams=common=health_info.health*0.6\ncmod_sync=H1MineB5\n"
	SIM_TIME = 1024.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxDataLive.inherit_on == true, "B5-E4: inherit_on == true")
	check(EnemyParamsMod.follow == false, "B5-E4: new host is not guest so follow == false")
	check(last_ep() == "common=health_info.health*4", "B5-E4: inherited host keeps old host *4, got " .. tostring(last_ep()))

	-- 回飞船 -> 按自己的 *0.6
	go("menu", { mk_player(ME, true), mk_player("p_b5_c", false) })
	SIM_TIME = 1026.0
	WorldManager.update(WorldManager, 1.0)
	SIM_TIME = 1027.5
	WorldManager.update(WorldManager, 1.0)
	check(HellBoxDataLive.inherit_on == false, "B5-E4 ship: inherit ended")
	check(last_ep() == "common=health_info.health*0.6", "B5-E4 ship: switches to my own *0.6, got " .. tostring(last_ep()))

	os.getenv = orig_getenv
	io.open = orig_io_open
	EnemyParamsMod = nil
	HellBoxDataLive.params_cmd = nil
	HellBoxDataLive.mods_cmd = nil
	HellBoxDataLive.inherit_data = nil
	NetworkGlobal.lobby = nil
	SIM_TIME = 1030.0
	HellBoxRoomGate.mixed()
end

print(string.format("FOLLOW_HOST_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
