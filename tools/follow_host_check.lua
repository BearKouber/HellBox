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
SteamLobby = {
	set_data = function(lob, k, v)
		LOBBY_STORE[lob] = LOBBY_STORE[lob] or {}
		LOBBY_STORE[lob][k] = v
	end,
	data = function(lob, k)
		return LOBBY_STORE[lob] and LOBBY_STORE[lob][k] or ""
	end,
}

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
check(enc == "HBF1|carry=1;drop=0;supply=1;dh_hidden=1;eight_players=1;split=0", "encode format: " .. tostring(enc))
local dec = HellBoxFollow.decode(enc)
check(dec and dec.carry == true and dec.drop == false and dec.supply == true
	and dec.dh_hidden == true and dec.eight_players == true and dec.split == false, "decode roundtrip")

-- 房主开着全部 6 项广播
NetworkGlobal.lobby = make_lobby("LOB_1", true)
HellBoxCarryOn = true
HellBoxOptions.drop = true
HellBoxOptions.supply = true
HellBoxOptions.dh_hidden = true
HellBoxOptions.eight_players = true
own_split = true
SIM_TIME = 20
HellBoxFollow.refresh()
check(SteamLobby.data("LOB_1", "hellbox_follow") == "HBF1|carry=1;drop=1;supply=1;dh_hidden=1;eight_players=1;split=1",
	"host publishes all 6 true: " .. tostring(SteamLobby.data("LOB_1", "hellbox_follow")))

-- 房主关掉 HellBox -> 广播全 0
HellBoxAlive._on = false
SIM_TIME = 22
HellBoxFollow.refresh()
check(SteamLobby.data("LOB_1", "hellbox_follow") == "HBF1|carry=0;drop=0;supply=0;dh_hidden=0;eight_players=0;split=0",
	"host alive off publishes all 0: " .. tostring(SteamLobby.data("LOB_1", "hellbox_follow")))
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
check(HellBoxCameraLink.read_settings() == 3, "camera_link follows standalone cam mode 3")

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
check(HellBoxCameraLink.read_settings() == 1, "camera_link follows standalone cam mode 1")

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

print(string.format("FOLLOW_HOST_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
