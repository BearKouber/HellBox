-- 离线校验：netplay.lua 回放专用高频基础层钩子「按需装卸」（2026-12-10 性能，第 8 项）
-- 用法（仓库根目录）：luajit.exe tools/replay_hooks_check.lua [mod/src/netplay.lua]
-- 校验：
--   1. 加载后 GameSession.* / EntityAux.owned 等 / GameObjectFieldsReplicator.read|write_fields /
--      NetworkRouter.transmit_* / Unit.level / Unit.flow_event 全部是原版函数（平时零额外开销）；
--   2. R.install_replay_hooks() 装上后按回放语义转发 / 拦截；重复装不叠层；
--   3. 走真正的 cleanup_replay_state（经游戏 shutdown 钩子触发）后全部成对还原为原版函数；
--   4. WorldManager 每帧对账：直接改 R.active 也会补装 / 补卸；
--   5. 期间被别的脚本包在外层的钩子：摘不掉的留在链里原样直通，其余照常还原，下次再装不重复包。
if jit and jit.off then jit.off() end

local NETPLAY_PATH = arg[1] or "mod/src/netplay.lua"
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

-- ---------------------------------------------------------------- 假引擎
local calls = {}
local function rec(name) return function(...) calls[#calls + 1] = name; return "orig:" .. name end end

local GS_METHODS = {
	"in_session", "game_session_host", "other_peers", "synchronized_peers", "peers",
	"host_error", "broken_connection", "wants_to_leave", "leave", "shutdown_game_session_host",
	"make_game_session_host", "game_object_exists", "game_object_type", "game_object_is_type",
	"game_object_owned", "game_object_owner", "objects_owned_by",
	"game_object_field", "game_object_field_batched",
	"set_game_object_field", "create_game_object", "destroy_game_object", "migrate_game_object",
}
GameSession = {}
for _, m in ipairs(GS_METHODS) do GameSession[m] = rec("gs." .. m) end
EntityAux = {
	owned = rec("ea.owned"), owned_go_id = rec("ea.owned_go_id"),
	owner = rec("ea.owner"), owner_go_id = rec("ea.owner_go_id"),
	go_id = function(u) return 42 end,
	set_network_session = function() end,
}
GameObjectFieldsReplicator = { read_fields = rec("gofr.read"), write_fields = rec("gofr.write") }
NetworkRouter = {}
local TX = { "transmit_to_all", "transmit_to_all_others", "transmit_to_all_others_except", "transmit_to", "transmit_to_specified" }
for _, m in ipairs(TX) do NetworkRouter[m] = rec("nr." .. m) end
Unit = { level = rec("unit.level"), flow_event = rec("unit.flow_event"), alive = function() return true end }
WorldManager = { update = function(self, dt) calls[#calls + 1] = "wm.update" end }
shutdown = function() calls[#calls + 1] = "game.shutdown" end
Boot = {} -- 有 Boot / WorldManager 才装第二部分（运行时适配层）

-- 记下每个被管理函数的原版
local function snapshot()
	local s = {}
	for _, m in ipairs(GS_METHODS) do s["gs." .. m] = GameSession[m] end
	for _, m in ipairs({ "owned", "owned_go_id", "owner", "owner_go_id" }) do s["ea." .. m] = EntityAux[m] end
	s["gofr.read_fields"] = GameObjectFieldsReplicator.read_fields
	s["gofr.write_fields"] = GameObjectFieldsReplicator.write_fields
	for _, m in ipairs(TX) do s["nr." .. m] = NetworkRouter[m] end
	s["unit.level"] = Unit.level
	s["unit.flow_event"] = Unit.flow_event
	return s
end
local function diff_count(a, b)
	local n = 0
	for k, v in pairs(a) do if b[k] ~= v then n = n + 1 end end
	return n
end

local ORIG = snapshot()
local TOTAL = 0
for _ in pairs(ORIG) do TOTAL = TOTAL + 1 end

dofile(NETPLAY_PATH)
local R = rawget(_G, "HellBoxNetPlayState")
check(type(R) == "table", "HellBoxNetPlayState exported")
check(type(R.install_replay_hooks) == "function" and type(R.uninstall_replay_hooks) == "function",
	"install/uninstall_replay_hooks exported on R")

-- 1. 加载后零钩子
check(diff_count(ORIG, snapshot()) == 0, "1: after load all " .. TOTAL .. " hot functions are still the originals")
check(R._dyn_hooks and R._dyn_hooks.installed == false, "1: dyn hooks not installed at load")

-- 2. 装上 + 回放语义
local vs = {}
vs.game_object_field = function(self, gid, f) return "vs:" .. tostring(gid) .. ":" .. tostring(f) end
vs.game_object_owner = function(self, gid) return "vs_owner:" .. tostring(gid) end
R.vsession = vs
R.active = true
R.install_replay_hooks()
check(diff_count(ORIG, snapshot()) == TOTAL, "2: install wraps all " .. TOTAL .. " functions")
check(#R._dyn_hooks.list == TOTAL, "2: registry holds " .. TOTAL .. " entries, got " .. #R._dyn_hooks.list)
local after_first = snapshot()
R.install_replay_hooks()
check(diff_count(after_first, snapshot()) == 0 and #R._dyn_hooks.list == TOTAL, "2: second install is a no-op (no double wrap)")

check(GameSession.game_object_field(vs, 7, "hp") == "vs:7:hp", "2: GameSession.game_object_field routes vsession")
calls = {}
check(GameSession.game_object_field("real_session", 7, "hp") == "orig:gs.game_object_field" and calls[1] == "gs.game_object_field",
	"2: GameSession on a real session passes through")
check(EntityAux.owned("u") == false and EntityAux.owned_go_id(3) == false, "2: EntityAux.owned/owned_go_id false during replay")
check(EntityAux.owner("u") == "vs_owner:42" and EntityAux.owner_go_id(9) == "vs_owner:9", "2: EntityAux.owner* answer from vsession")
calls = {}
check(NetworkRouter.transmit_to({}, "peer", "rpc_x") == nil and #calls == 0, "2: outbound RPC swallowed during replay")
GameObjectFieldsReplicator.write_fields({ network_session = vs }, {})
check(#calls == 0, "2: write_fields on vsession is blocked")
R.suppress_death_fx = true
calls = {}
check(Unit.flow_event("u", "on_dead") == nil and #calls == 0, "2: on_dead flow suppressed while seeking")
check(Unit.flow_event("u", "on_spawn") == "orig:unit.flow_event", "2: other flow events pass through")
R.suppress_death_fx = false
R.unit_level_override = R.unit_level_override or {}
R.unit_level_override["lu"] = "override_level"
check(Unit.level("lu") == "override_level" and Unit.level("other") == "orig:unit.level", "2: Unit.level override")

-- 3. 真正的 cleanup_replay_state（游戏 shutdown 钩子：R.active 时调用 cleanup_replay_state(false)）
calls = {}
shutdown()
check(R.active == false, "3: cleanup_replay_state cleared R.active")
check(diff_count(ORIG, snapshot()) == 0, "3: cleanup_replay_state restored all " .. TOTAL .. " originals")
check(R._dyn_hooks.installed == false and #R._dyn_hooks.list == 0, "3: registry emptied")
check(calls[#calls] == "game.shutdown", "3: original shutdown still called")

-- 4. 每帧对账
R.active = true
WorldManager.update(WorldManager, 0.016)
check(diff_count(ORIG, snapshot()) == TOTAL, "4: WM reconcile installs when R.active flipped on directly")
R.active = false
WorldManager.update(WorldManager, 0.016)
check(diff_count(ORIG, snapshot()) == 0, "4: WM reconcile restores when R.active flipped off directly")
calls = {}
WorldManager.update(WorldManager, 0.016)
check(calls[#calls] == "wm.update", "4: WorldManager.update still chains to the original")

-- 5. 别的脚本在回放期间把 EntityAux.owned 包在外层
R.vsession = vs -- 第 3 步的 cleanup 已清掉
R.active = true
R.install_replay_hooks()
local ours = EntityAux.owned
local outer = function(u) return ours(u) end
EntityAux.owned = outer
R.active = false
R.uninstall_replay_hooks()
check(EntityAux.owned == outer, "5: foreign outer wrapper left untouched")
check(diff_count(ORIG, snapshot()) == 1, "5: every other function restored (only ea.owned differs)")
calls = {}
check(EntityAux.owned("u") == "orig:ea.owned", "5: stuck wrapper is a transparent pass-through when not replaying")
R.active = true
R.install_replay_hooks()
check(EntityAux.owned == outer, "5: reinstall does not wrap ea.owned a second time")
check(#R._dyn_hooks.list == TOTAL - 1, "5: reinstall registers the remaining " .. (TOTAL - 1))
check(EntityAux.owned("u") == false, "5: stuck wrapper still applies replay semantics while active")
R.active = false
R.uninstall_replay_hooks()
EntityAux.owned = ORIG["ea.owned"]

print(string.format("REPLAY_HOOKS_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
