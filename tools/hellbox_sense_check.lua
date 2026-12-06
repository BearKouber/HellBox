-- 离线校验：HellBox 控件 K29（hellbox_controls_sense.lua）
-- 接入真实 hellbox_bus.lua / custom_modifiers.lua / hellbox_controls.lua，
-- 严格按原版 CameraManager / CameraShakeSettings / Hud / PatrolManager 签名校验。
-- 用法：luajit tools/hellbox_sense_check.lua
local PASS, FAIL = 0, 0
local function check(cond, msg)
	if cond then
		PASS = PASS + 1
	else
		FAIL = FAIL + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end
local function approx(a, b, eps)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 1e-4)
end

-- ============================================================================ 0. 静态卫生检查
do
	local fh = io.open("mod/src/hellbox_controls_sense.lua", "rb")
	check(fh ~= nil, "S0.1 能打开 mod/src/hellbox_controls_sense.lua")
	if fh then
		local txt = fh:read("*a")
		fh:close()
		check(txt:sub(1, 3) ~= "\239\187\191", "S0.2 无 UTF-8 BOM")
		check(txt:find("\r\n", 1, true) == nil, "S0.3 纯 LF 换行")
		local has_top_local, has_top_return = false, false
		for line in (txt .. "\n"):gmatch("([^\n]*)\n") do
			if line:match("^local%s+") then has_top_local = true end
			if line:match("^return%f[%W]") then has_top_return = true end
		end
		check(not has_top_local, "S0.4 无顶层 local")
		check(not has_top_return, "S0.5 无顶层 return")
	end
end

-- ============================================================================ 1. 真实底座 + 原版签名桩环境
os.getenv = function() return nil end
local SIM_TIME = 10.0
local GATE_BLOCKED = false
local CUR_STATE_NAME = "game"
local CUR_STATE = nil
local RECT_LOG = {}
local TEXT_LOG = {}
local SENT_PATROLS = nil
local DRAWN_PATROLS = nil
local LAST_SHAKE = nil
local LAST_INTERP = 0.60
local LAST_OFFSET = { 0, 0, 0 }
local GIVE_AMMO_RPCS = 0
local HUD_PLUGINS = {}

Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function() return true end,
	resolution = function() return 1920, 1080 end,
}
REAL_TIME_DT = 0.05
ENGINE_DT = 0.05

function HellBoxLog() end
HellBoxRoomGate = {
	play_blocked = function() return GATE_BLOCKED end,
	plain_guest = function() return GATE_BLOCKED end,
}
HellBoxHop = { config = { no_screen_shake = "0" } }

math.clamp = function(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end
math.lerp = function(a, b, t) return a + (b - a) * t end
table.clone = function(t)
	if type(t) ~= "table" then return t end
	local o = {}
	for k, v in pairs(t) do o[k] = type(v) == "table" and table.clone(v) or v end
	return o
end
array = {
	append = function(dst, src)
		dst = dst or {}
		for _, v in ipairs(src or {}) do dst[#dst + 1] = v end
		return dst
	end,
}

Vector2 = function(x, y) return { x = x or 0, y = y or 0, [1] = x or 0, [2] = y or 0 } end
Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0, [1] = 0, [2] = 0, [3] = 0 } end,
	up = function() return { x = 0, y = 0, z = 1, [1] = 0, [2] = 0, [3] = 1 } end,
	to_elements = function(v) return v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0 end,
}, {
	__call = function(_, x, y, z)
		return { x = x or 0, y = y or 0, z = z or 0, [1] = x or 0, [2] = y or 0, [3] = z or 0 }
	end,
})
Vector3Aux = {
	box = function(dst, v)
		dst = dst or {}
		dst.x, dst.y, dst.z = v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0
		return dst
	end,
	unbox = function(b)
		if type(b) ~= "table" then return Vector3(0, 0, 0) end
		return Vector3(b.x or b[1] or 0, b.y or b[2] or 0, b.z or b[3] or 0)
	end,
}
Color = function(a, r, g, b) return { a, r, g, b } end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	world_position = function(u) return Vector3(u._x or 0, u._y or 0, u._z or 0) end,
	has_node = function() return false end,
}

EntityAux = {
	owned = function(u) return type(u) == "table" and u._owned ~= false end,
	owner = function(u) return type(u) == "table" and u._owner_peer or 1 end,
	has_component = function(u, c)
		if type(u) ~= "table" then return false end
		if c == "character" then return u._is_player == true end
		if c == "enemy" then return u._is_enemy == true end
		if c == "health" then return u._health ~= nil end
		return false
	end,
	has_component_master = function(u, c)
		return type(u) == "table" and u._owned ~= false and EntityAux.has_component(u, c)
	end,
	state = function(u, c) return c == "health" and u._health or nil end,
	state_master = function(u, c) return (u._owned ~= false and c == "health") and u._health or nil end,
	queue_command_master = function(u, comp, cmd, arg)
		if comp == "health" and cmd == "set_hitpoints" and u._health then
			u._health.hitpoints_real = arg
			u._health.hitpoints = math.ceil(arg)
		elseif comp == "inventory" and cmd == "ammo_pickup" then
			-- 严格校验第 4 参 pickup_unit 非空（缺第 4 参会触发 AmmoBackpackComponent Unit.name_hash(nil) 闪退！）
			assert(Unit.alive(arg), "inventory ammo_pickup must pass alive pickup_unit as arg4")
			GIVE_AMMO_RPCS = GIVE_AMMO_RPCS + 1
		end
	end,
}

Gui = {
	rect = function(gui, pos, sz, col) RECT_LOG[#RECT_LOG + 1] = { pos = pos, sz = sz, col = col } end,
}

-- 原版真实 CameraShakeSettings：amplitude 是 { x = ..., y = ... } 表，绝非 number！且无 is_explosion / is_gunfire！
CameraShakeSettings = {
	grenade = { duration = 0.6, amplitude = { x = 0.05, y = 0.10 }, frequency = { x = 5, y = 6 } },
	artillery = { duration = 0.5, amplitude = { x = 0.05, y = 0.15 }, frequency = { x = 10, y = 8 } },
	assaultrifle = { duration = 0.2, amplitude = { x = 0.0, y = 0.02 }, frequency = { x = 3, y = 10 } },
}

CameraManager = {
	screen_resolution = { width = 1920, height = 1080 },
	viewport = {
		world_to_viewport = function(_, pos)
			-- z >= 0 在镜头正面（y/z depth > 0），_behind=true 模拟在镜头背面 depth < 0
			if (pos.z or pos[3] or 0) < -50 then
				return Vector3(960, 540, -1.0)
			end
			return Vector3(960, 540, 10.0)
		end,
	},
	set_follow_position_interp = function(_, v) LAST_INTERP = v end,
	set_offset = function(_, v) LAST_OFFSET = { v.x or v[1] or 0, v.y or v[2] or 0, v.z or v[3] or 0 } end,
	-- 原版真实方法名是 add_shake(self, shake_settings, source_pos)，绝无 .shake 方法！
	add_shake = function(_, s) LAST_SHAKE = s end,
}

PatrolManager = {
	patrols = { { position = { x = 1, y = 2 }, amount = 1 }, { position = { x = 3, y = 4 }, amount = 2 } },
	send_patrol_info = function(self) SENT_PATROLS = #self.patrols end,
	get_patrol_hud_info = function(self)
		local out = {}
		for _, p in ipairs(self.patrols) do out[#out + 1] = p end
		return out
	end,
}

-- 原版真实签名：Hud.draw_map(self, dt, avatar_unit, hud_info, hd_gui, player_idx) —— hud_info 是第 4 参数！
Hud = {
	patrol_manager = PatrolManager,
	register_plugin = function(_, fn)
		local id = #HUD_PLUGINS + 1
		HUD_PLUGINS[id] = fn
		return id
	end,
	unregister_plugin = function(_, id) HUD_PLUGINS[id] = nil end,
	draw_map = function(self, dt, avatar_unit, hud_info, hd_gui, player_idx)
		assert(type(dt) == "number" and type(hud_info) == "table", "Hud.draw_map signature is (self, dt, unit, hud_info, gui, idx)")
		if (hud_info.patrols_update_timer or 0) >= 1.0 then
			hud_info.patrols_info = array.append(hud_info.patrols_info, table.clone(self.patrol_manager:get_patrol_hud_info()))
		end
		DRAWN_PATROLS = #(hud_info.patrols_info or {})
	end,
}

HealthComponent = {
	calculate_damage = function(unit, power) return power or 0, 1, false end,
	command_master = function() end,
	filter_slave_command = function() end,
	command_slave = function() end,
	trigger_rpc_event_to = function() end,
}
InventoryComponent = {
	ammo_pickup = function() GIVE_AMMO_RPCS = GIVE_AMMO_RPCS + 1 end,
}
StateGame = { on_exit = function() end }
WorldManager = { update = function() end }
Boot = {
	state_machine = {
		get_current_state_name = function() return CUR_STATE_NAME end,
		get_current_state = function() return CUR_STATE end,
	},
}

assert(loadfile("mod/src/hellbox_bus.lua"))()
assert(loadfile("mod/src/custom_modifiers.lua"))()
assert(loadfile("mod/src/hellbox_controls.lua"))()
assert(loadfile("mod/src/hellbox_controls_enemy.lua"))()
assert(loadfile("mod/src/hellbox_controls_squad.lua"))()
assert(loadfile("mod/src/hellbox_controls_sense.lua"))()

local B = HellBoxBus
local C = HellBoxControls
local CM = CustomModifiersMod
B.install_hooks()
C.install_sense_hooks()

local function set_params(tbl)
	local parts = {}
	for k, v in pairs(tbl or {}) do
		if type(v) == "boolean" then
			parts[#parts + 1] = k .. "=" .. (v and "1" or "0")
		else
			parts[#parts + 1] = k .. "=" .. tostring(v)
		end
	end
	if #parts == 0 then CM.apply_mods("reset") else CM.apply_mods(table.concat(parts, ";")) end
end

local function make_hd_gui()
	return {
		gui = {},
		ui_scale_user = 1,
		current_font = "body",
		move = function() end,
		set_ignore_position_scale = function() end,
		set_current_font = function() end,
		text = function(_, str, pos, col) TEXT_LOG[#TEXT_LOG + 1] = { str = str, pos = pos, col = col } end,
	}
end

local function run_all_hud_plugins()
	local g = make_hd_gui()
	for _, fn in pairs(HUD_PLUGINS) do
		fn(g, 0.05)
	end
end

-- ============================================================================ 2. E199 醉酒飘移镜头（单独关闭摇晃时偏移归零 + 退局完整还原）
do
	C.reset_sense()
	LAST_INTERP = 0.60; LAST_OFFSET = { 0, 0, 0 }
	CUR_STATE = { generated_level = { seed = 1 }, camera_manager = CameraManager, hud = Hud, players = {} }
	set_params({ k29_cam_interp = 0.30, k29_drunk_amp = 1.0 })
	SIM_TIME = 12.3
	C.tick_sense(CUR_STATE, 0.1)
	check(approx(LAST_INTERP, 0.30) and (math.abs(LAST_OFFSET[1]) > 1e-3 or math.abs(LAST_OFFSET[2]) > 1e-3), "E199.1 开启醉酒镜头设置 interp=0.30 与非零摇晃偏移")

	-- 边界还原坑：玩家只把 k29_drunk_amp 关回 0.0，但保留 k29_cam_interp = 0.30！offset 必须立刻归零！
	set_params({ k29_cam_interp = 0.30, k29_drunk_amp = 0.0 })
	C.tick_sense(CUR_STATE, 0.1)
	check(approx(LAST_INTERP, 0.30) and approx(LAST_OFFSET[1], 0) and approx(LAST_OFFSET[2], 0), "E199.2 仅关闭醉酒摇晃但保留滞后惯性时，镜头偏移立即归零不卡歪")

	-- 退局完整还原 interp=0.60 与 offset=(0,0,0)
	set_params({ k29_cam_interp = 0.30, k29_drunk_amp = 1.0 })
	C.tick_sense(CUR_STATE, 0.1)
	B.reset_session(true)
	check(approx(LAST_INTERP, 0.60) and approx(LAST_OFFSET[1], 0) and approx(LAST_OFFSET[2], 0), "E199.3 退局 reset_session 完整还原 interp=0.60 与零偏移")
end

-- ============================================================================ 3. E200 屏幕震动幅度倍率（真实 CameraManager:add_shake + amplitude={x,y} 深克隆 + 尊重 HellBoxHop 防晕）
do
	LAST_SHAKE = nil
	HellBoxHop.config.no_screen_shake = "0"
	set_params({ k29_shake_mult = 3.0, k29_shake_scope = "explosions" })

	-- 3a) 爆炸震动（CameraShakeSettings.grenade：amplitude = { x = 0.05, y = 0.10 }）放大 3 倍且绝不污染原表！
	CameraManager:add_shake(CameraShakeSettings.grenade)
	check(type(LAST_SHAKE) == "table" and type(LAST_SHAKE.amplitude) == "table"
		and approx(LAST_SHAKE.amplitude.x, 0.15) and approx(LAST_SHAKE.amplitude.y, 0.30), "E200.1 CameraManager:add_shake 缩放真实 amplitude={x,y} 表至 3 倍")
	check(approx(CameraShakeSettings.grenade.amplitude.x, 0.05) and approx(CameraShakeSettings.grenade.amplitude.y, 0.10), "E200.2 原版 CameraShakeSettings.grenade.amplitude 子表未被污染")

	-- 3b) 仅爆炸与重击模式下，普通步枪开火（CameraShakeSettings.assaultrifle）保持原版不放大
	CameraManager:add_shake(CameraShakeSettings.assaultrifle)
	check(type(LAST_SHAKE) == "table" and approx(LAST_SHAKE.amplitude.y, 0.02), "E200.3 仅爆炸模式下步枪微震保持原版幅度 0.02")

	-- 3c) 开启真实「关闭画面震动」（HellBoxHop.config.no_screen_shake == "1"）时不强行放大震屏
	HellBoxHop.config.no_screen_shake = "1"
	CameraManager:add_shake(CameraShakeSettings.artillery)
	check(LAST_SHAKE == nil or approx(LAST_SHAKE.amplitude.y, 0.15), "E200.4 尊重真实 HellBoxHop.config.no_screen_shake 防晕开关")
	HellBoxHop.config.no_screen_shake = "0"
end

-- ============================================================================ 4. E201 周期眨眼黑屏 & E203 低血暗角（必须真实挂载 HUD 插件自动渲染 + 负血钳位 + 暂停归零）
do
	C.reset_sense(); B.reset_session(false)
	RECT_LOG = {}; HUD_PLUGINS = {}
	SIM_TIME = 100.0
	local p1 = {
		_alive = true, _is_player = true, _owned = true,
		_health = { hitpoints = -50, hitpoints_real = -50, max_hitpoints = 100, is_dead = false, is_downed = true },
	}
	CUR_STATE = {
		is_server = true,
		generated_level = { seed = 1 },
		hud = Hud,
		camera_manager = CameraManager,
		players = { { player_go = { exists = function() return true end, get = function(_, k) return k == "avatar_unit" and p1 or nil end } } },
		entity_manager = { component_name_to_contexts = { health = { master = { [p1] = { state = p1._health } }, slave = { [p1] = { state = p1._health } } } } },
	}
	set_params({ k29_blink_sec = 20, k29_blink_dur = 1.8, k29_blink_style = "eyelids", k29_lowhp_alpha = 0.7, k29_lowhp_style = "red" })
	B.tick(0.1)
	check(approx(C._k29_lowhp_cur_alpha, 0.7), "E203.1 倒地负血 (-50/100) 严格钳位至 alpha=0.7 不算爆")

	SIM_TIME = 120.5; B.tick(0.1)
	SIM_TIME = 121.0; B.tick(0.1)
	-- 注意：绝不手工调 C.draw_k29_overlays，必须由游戏正常驱动 HUD 插件自动绘制出 Gui.rect！
	run_all_hud_plugins()
	check(#RECT_LOG >= 6, "E201/E203.2 经真实 Hud:register_plugin 自动绘制低血四边暗角与上下眼皮遮罩（非未挂载死函数）")

	-- 暂停时自动归零不遮挡菜单
	RECT_LOG = {}
	CUR_STATE.is_paused = true
	B.tick(0.1)
	run_all_hud_plugins()
	check(C._k29_blink_alpha == 0, "E201.3 暂停状态下眨眼黑屏立即归零")
	CUR_STATE.is_paused = false
end

-- ============================================================================ 5. E202 故障雷达（房主 send_patrol_info + 原版第 4 参数 Hud.draw_map + 扫描周期不漏红点）
do
	set_params({ k29_radar_jam_on = true })
	PatrolManager:send_patrol_info()
	check(SENT_PATROLS == 0 and #PatrolManager.patrols == 2, "E202.1 房主向全房间广播空巡逻列表且保留服务器真实巡逻表")

	local hinfo = { patrols_info = { { 1 } }, patrols_update_timer = 1.5 } -- 触发扫描周期 >= 1.0！
	-- 原版真实第 4 参数为 hud_info！
	Hud:draw_map(0.05, {}, hinfo, make_hd_gui(), 1)
	check(DRAWN_PATROLS == 0, "E202.2 原版 6 参数签名 Hud:draw_map 在扫描刷新帧依然彻底屏蔽敌军红点")
end

-- ============================================================================ 6. E204 随机赏金敌军标记（头顶 3D->2D 投影标记 + 镜头背面防倒影 + despawn 不发奖 + 远端客机同步奖励）
do
	C.reset_sense()
	RECT_LOG = {}; TEXT_LOG = {}; GIVE_AMMO_RPCS = 0
	SIM_TIME = 200.0
	local p_host = { _alive = true, _is_player = true, _owned = true, _health = { hitpoints = 50, hitpoints_real = 50, max_hitpoints = 100 } }
	local p_client = { _alive = true, _is_player = true, _owned = false, _owner_peer = 2, _health = { hitpoints = 50, hitpoints_real = 50, max_hitpoints = 100, owner_peer_id = 2 } }
	local e1 = { _alive = true, _is_enemy = true, _x = 10, _y = 10, _z = 0, _health = { hitpoints = 200, is_dead = false } }
	local e2 = { _alive = true, _is_enemy = true, _x = 12, _y = 10, _z = 0, _health = { hitpoints = 200, is_dead = false } }
	local strat_slot = { name = "airstrike", cooldown_timer = 15.0 }
	local en_map = { [e1] = true }
	local client_ammo_sent = 0

	CUR_STATE = {
		is_server = true,
		generated_level = { seed = 1 },
		hud = Hud,
		camera_manager = CameraManager,
		network_router = {
			transmit_to = function(_, peer, rpc)
				if rpc == "rpc_give_ammunition" then client_ammo_sent = client_ammo_sent + 1 end
			end,
		},
		players = {
			{ player_go = { exists = function() return true end, get = function(_, k) return k == "avatar_unit" and p_host or nil end } },
			{ player_go = { exists = function() return true end, get = function(_, k) return k == "avatar_unit" and p_client or nil end } },
		},
		entity_manager = {
			component_name_to_contexts = {
				health = {
					master = { [p_host] = { state = p_host._health } },
					slave = { [p_host] = { state = p_host._health }, [p_client] = { state = p_client._health }, [e1] = { state = e1._health }, [e2] = { state = e2._health } },
				},
			},
			components = { health = HealthComponent },
			get_slave_entities = function(_, k) if k == "enemy" then return en_map end return {} end,
			get_master_entities = function(_, k)
				if k == "inventory" then return { [p_host] = { state = { stratagems = { strat_slot } } } } end
				return {}
			end,
		},
	}

	set_params({ k29_bounty_on = true, k29_bounty_sec = 15, k29_bounty_heal = 30, k29_bounty_ammo_on = true, k29_bounty_cd = 8 })
	B.tick(0.1)
	check(C._k29_bounty_unit == e1, "E204.1 房主选中存活敌军 e1 为赏金目标")

	-- 6a) 赏金怪在镜头正面时 HUD 必须在怪头顶投射标记；移到镜头背面（depth<0）时不画背面倒影标！
	RECT_LOG = {}; TEXT_LOG = {}
	run_all_hud_plugins()
	local drew_head_mark = false
	for _, t in ipairs(TEXT_LOG) do
		if (t.pos.x or t.pos[1]) > 400 then drew_head_mark = true end
	end
	for _, r in ipairs(RECT_LOG) do
		if (r.pos.x or r.pos[1]) > 400 then drew_head_mark = true end
	end
	check(drew_head_mark, "E204.2 赏金目标头顶通过 world_to_viewport 在战场画面上绘制醒目定位标")

	e1._z = -100 -- 模拟在镜头背面 depth < 0
	RECT_LOG = {}; TEXT_LOG = {}
	run_all_hud_plugins()
	local drew_behind = false
	for _, t in ipairs(TEXT_LOG) do if (t.pos.x or t.pos[1]) > 400 then drew_behind = true end end
	for _, r in ipairs(RECT_LOG) do if (r.pos.x or r.pos[1]) > 400 then drew_behind = true end end
	check(not drew_behind, "E204.3 赏金目标位于镜头背面（depth<=0）时不绘制错误倒影标")

	-- 6b) 脱战 despawn 消失（从实体表移除且 alive=false）清标重选，绝不白发奖
	en_map[e1] = nil
	e1._alive = false
	B.tick(0.1)
	check(C._k29_bounty_unit == nil and GIVE_AMMO_RPCS == 0, "E204.4 赏金怪脱战消失只清标重选、绝不白发奖")

	-- 6c) 刷新间隔后标出 e2，击杀（e2 死亡进入尸体态）由真实 enemy 模块触发全队奖励
	en_map = { [e2] = true }
	SIM_TIME = 220.0
	B.tick(0.1)
	check(C._k29_bounty_unit == e2, "E204.5 冷却后标出新赏金目标 e2")
	e2._health.hitpoints = -100
	e2._health.is_dead = true
	SIM_TIME = 220.5
	B.tick(0.2)
	check(approx(p_host._health.hitpoints_real, 80.0) and GIVE_AMMO_RPCS >= 1 and client_ammo_sent >= 1 and approx(strat_slot.cooldown_timer, 7.0), "E204.6 击杀赏金目标向房主与远端客机同步发放回血 30% + 弹药补给 + 减 8s 冷却")
end

print(string.format("HELLBOX_SENSE_CHECK: PASS=%d FAIL=%d", PASS, FAIL))
os.exit(FAIL == 0 and 0 or 1)
