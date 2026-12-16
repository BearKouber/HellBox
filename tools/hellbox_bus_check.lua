-- 离线校验：HellBox 公共底层总线（mod/src/hellbox_bus.lua）及 K01 接线
-- 用法：luajit.exe tools/hellbox_bus_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
local pass, fail = 0, 0
local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. tostring(msg))
	end
end

local function approx(a, b, eps)
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 1e-4)
end

-- 公共假环境（屏蔽真实 APPDATA）
os.getenv = function() return nil end
local SIM_TIME = 10.0
Application = {
	time_since_launch = function() return SIM_TIME end,
}

local BUS_LOGS = {}
function HellBoxLog(src, msg, lvl)
	BUS_LOGS[#BUS_LOGS + 1] = { src = src, msg = msg, lvl = lvl }
end

Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
	up = function() return { x = 0, y = 0, z = 1 } end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })

Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	get_data = function(u, k) return u and u._data and u._data[k] end,
	world_position = function(u) return { x = u.x or 0, y = u.y or 0, z = 0 } end,
}

EntityAux = {
	has_component = function(u, c) return type(u) == "table" and u._comps and u._comps[c] == true end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
	state = function(u, c) return type(u) == "table" and u._states and u._states[c] or nil end,
	state_master = function(u, c) return type(u) == "table" and u._mstates and u._mstates[c] or nil end,
	has_component_master = function(u, c) return type(u) == "table" and u._mstates and u._mstates[c] ~= nil end,
}

LuaSettingsManager = {
	get_settings_by_unit = function(self, u) return u and u._settings or nil end,
}

local wm_orig_calls = 0
WorldManager = {
	update = function(self, dt)
		wm_orig_calls = wm_orig_calls + 1
	end,
}

local cur_state = nil
local cur_state_name = "menu"
Boot = {
	state_machine = {
		get_current_state_name = function() return cur_state_name end,
		get_current_state = function() return cur_state end,
	},
}

-- 加载总线（此时 CharacterComponent / HealthComponent / ShieldComponent / StateGame 均未加载，测试延迟补装！）
dofile("mod/src/hellbox_bus.lua")
local B = HellBoxBus
check(type(B) == "table" and B.version == 1, "HellBoxBus loaded with version=1")

-- 延迟定义核心引擎类表
local last_qcm_cmds = {}
CharacterComponent = {
	queue_command_master = function(self, u, comp, cmd, val)
		last_qcm_cmds[#last_qcm_cmds + 1] = { u = u, comp = comp, cmd = cmd, val = val }
	end,
	update_masters = function(self, entities, dt)
		for u, spec in pairs(entities) do
			self:queue_command_master(u, spec.comp or "mover", spec.cmd or "move_speed", spec.val)
		end
		return "um_ok"
	end,
	handle_animation_updates = function(self, unit, ctx, dt)
		ctx._seen_anim_speed = ctx.state.mover_state.move_speed
		if ctx._throw_anim then error("anim_boom") end
		return "anim_ok"
	end,
}

local function make_health_cls()
	local cls = {}
	function cls.calculate_damage(unit, power, armorignore, armorpiercing, angle_incidence, angle_hit, delta_time, ignore_armor)
		local hs = EntityAux.state(unit, "health")
		if power <= 0 then return 0, 0, false end
		local armor = 0
		if not armorignore and not ignore_armor and hs then
			armor = hs.armor_min or 0
			if armorpiercing then armor = math.max(0, armor - 15) end
		end
		local dmg = math.max((power - armor) * (delta_time or 1), 0)
		local lethal = hs and (hs.hitpoints - dmg <= (hs.constitution or 0)) or false
		return dmg, 1, lethal
	end
	function cls.command_master(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			if data._throw then error("hc_cm_err") end
			if data._nested_fn then data._nested_fn() end
			local d, z, l = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
			data._last_calc = { d = d, z = z, l = l }
			if type(ctx) == "table" and type(ctx.state) == "table" and type(ctx.state.hitpoints_real) == "number" then
				data._seen_invincible = ctx.state.invincible
				if not ctx.state.invincible then
					ctx.state.hitpoints_real = ctx.state.hitpoints_real - d
				end
			end
			return d, z, l
		elseif cmd == "request_do_damage" then
			-- 模拟原版 rpc_on_damage_request -> request_do_damage -> on_damage_taken_master
			local d = type(data) == "table" and tonumber(data.damage_hitpoints) or 0
			if type(ctx) == "table" and type(ctx.state) == "table" and type(ctx.state.hitpoints_real) == "number" then
				if type(data) == "table" then data._seen_invincible = ctx.state.invincible end
				if not ctx.state.invincible then
					ctx.state.hitpoints_real = ctx.state.hitpoints_real - d
				end
			end
			return d
		elseif cmd == "set_hitpoints" then
			-- 模拟原版 set_hitpoints（不检查 invincible，直接改 hitpoints_real）
			local nhp = type(data) == "table" and data.new_hitpoints or data
			if type(ctx) == "table" and type(ctx.state) == "table" and type(nhp) == "number" then
				ctx.state.hitpoints_real = nhp
			end
			return nhp
		end
		return "other_cmd"
	end
	function cls.filter_slave_command(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			local d, z, l = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
			return d, z, l
		end
	end
	function cls.command_slave(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			local d, z, l = HealthComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
			return d, z, l
		end
	end
	return cls
end
HealthComponent = make_health_cls()

ShieldComponent = {
	calculate_damage = function(unit, power, armorignore, armorpiercing, angle_incidence, angle_hit, delta_time)
		local ss = EntityAux.state(unit, "shield")
		if power <= 0 then return 0, 0, false end
		local armor = (not armorignore and ss) and (ss.armor_min or 0) or 0
		local dmg = math.max((power - armor) * (delta_time or 1), 0)
		local broken = ss and (ss.shieldpoints - dmg <= 0) or false
		return dmg, broken
	end,
	command_master = function(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			if data._throw then error("sc_cm_err") end
			local d, b = ShieldComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time)
			return d, b
		end
	end,
	filter_slave_command = function(self, unit, ctx, cmd, data)
		if cmd == "do_damage" then
			local d, b = ShieldComponent.calculate_damage(unit, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time)
			return d, b
		end
	end,
}

local sg_exit_calls = 0
StateGame = {
	on_exit = function(self) sg_exit_calls = sg_exit_calls + 1 end,
}

-- 触发一次 WorldManager.update -> 延迟幂等补装全部挂钩，并记日志
WorldManager:update(0.016)
check(wm_orig_calls == 1, "WorldManager.update forwarded")
check(CharacterComponent._hb_bus_speed == true and CharacterComponent._hb_bus_anim == true, "CharacterComponent hooks installed in tick")
check(HealthComponent._hb_bus_hc_cm == true and HealthComponent._hb_bus_hc_fsc == true and HealthComponent._hb_bus_hc_cs == true and HealthComponent._hb_bus_calc == true, "HealthComponent hooks installed")
check(ShieldComponent._hb_bus_sc_cm == true and ShieldComponent._hb_bus_sc_fsc == true and ShieldComponent._hb_bus_calc == true, "ShieldComponent hooks installed")
check(StateGame._hb_bus_sg == true, "StateGame.on_exit hook installed")

local log_n_after_install = #BUS_LOGS
check(log_n_after_install >= 9, "install logs written: " .. tostring(log_n_after_install))
-- 再跑一帧：幂等，不重复打日志
WorldManager:update(0.016)
check(#BUS_LOGS == log_n_after_install, "idempotent tick does not duplicate install logs")

-- 模拟 HealthComponent 类表被替换：下一帧必须自动重装
HealthComponent = make_health_cls()
check(HealthComponent._hb_bus_calc == nil, "fresh HealthComponent table has no mark")
WorldManager:update(0.016)
check(HealthComponent._hb_bus_calc == true and HealthComponent._hb_bus_hc_cm == true, "reinstalled hooks after class table replaced")

-- ============================================================================
-- 测试 1：贡献者注册 / 覆盖 / 删除 / 非法值 / 异常限频 / 伤害允许 0
-- ============================================================================
local p1 = { _comps = { character = true }, _owned = true, _states = {}, _mstates = {} }
local e1 = { _comps = { enemy = true }, _states = {}, _mstates = {} }

B.add("speed", "t1", function() return 1.5 end)
check(approx(B.speed_mult(nil, p1), 1.5), "speed contrib basic 1.5")
check(approx(B.speed_mult(nil, e1), 1.0), "speed_mult ignores non-player")
-- 同 id 覆盖
B.add("speed", "t1", function() return 2.0 end)
check(approx(B.speed_mult(nil, p1), 2.0), "speed contrib overwrite")
-- 非法值：nil / NaN / inf / 负数 全当 1.0（批次 2 C 部分起 speed 允许贡献者明确返回 0 以支持 0% 站桩换弹/开火）
B.add("speed", "bad_nil", function() return nil end)
B.add("speed", "bad_nan", function() return 0 / 0 end)
B.add("speed", "bad_inf", function() return math.huge end)
B.add("speed", "bad_neg", function() return -2.0 end)
B.add("speed", "bad_err", function() error("boom_speed") end)
local logs_before_err = #BUS_LOGS
for _ = 1, 5 do
	check(approx(B.speed_mult(nil, p1), 2.0), "speed ignores nil/NaN/inf/neg/err")
end
-- 报错按 id 限频最多 3 次
local err_logged = #BUS_LOGS - logs_before_err
check(err_logged == 3, "contrib error log rate-limited to 3, got " .. tostring(err_logged))

-- 删除与上下限钳制（正值连乘仍钳在 [0.2, 3.0]，仅明确返回 0 时输出 0.0）
B.add("speed", "t2", function() return 5.0 end)
check(approx(B.speed_mult(nil, p1), 3.0), "speed clamped to max 3.0")
B.add("speed", "t1", function() return 0.05 end)
B.remove("speed", "t2")
check(approx(B.speed_mult(nil, p1), 0.2), "speed positive clamped to min 0.2")
B.add("speed", "zero_stop", function() return 0 end)
check(approx(B.speed_mult(nil, p1), 0.0), "speed allows explicit 0 to stand still")
B.remove("speed", "zero_stop")
for _, k in ipairs({ "t1", "bad_nil", "bad_nan", "bad_inf", "bad_neg", "bad_err" }) do
	B.remove("speed", k)
end
check(approx(B.speed_mult(nil, p1), 1.0), "speed back to 1.0 after remove")

-- damage 允许返回 0，钳制 [0, 20]
B.add("damage", "d_zero", function() return 0 end)
check(approx(B.damage_mult(nil, e1, {}, "health"), 0.0), "damage allows 0")
B.add("damage", "d_zero", function() return 50 end)
check(approx(B.damage_mult(nil, e1, {}, "health"), 20.0), "damage clamped to max 20.0")
B.add("damage", "d_neg", function() return -3 end)
check(approx(B.damage_mult(nil, e1, {}, "health"), 20.0), "damage negative treated as 1.0")
B.remove("damage", "d_zero")
B.remove("damage", "d_neg")

-- active_fn 跳过
local active_flag = false
B.add("speed", "act_test", function() return 1.8 end, function() return active_flag end)
check(approx(B.speed_mult(nil, p1), 1.0), "inactive contrib skipped")
active_flag = true
check(approx(B.speed_mult(nil, p1), 1.8), "active contrib applied")
B.remove("speed", "act_test")

-- ============================================================================
-- 测试 2：移速当帧拦截 100 帧不累乘 + 动画上限防滑步（含抛错恢复）
-- ============================================================================
B.add("speed", "s15", function() return 1.5 end)
local base_speed = 5.0
for frame = 1, 100 do
	last_qcm_cmds = {}
	local r = CharacterComponent:update_masters({
		[p1] = { comp = "mover", cmd = "move_speed", val = base_speed },
	}, 0.016)
	if frame == 1 or frame == 100 then
		check(r == "um_ok" and #last_qcm_cmds == 1 and approx(last_qcm_cmds[1].val, 7.5),
			"frame " .. frame .. " speed exact 7.5 (no compounding)")
	end
end
-- 非 move_speed 命令不动
last_qcm_cmds = {}
CharacterComponent:update_masters({
	[p1] = { comp = "mover", cmd = "jump_height", val = 4.0 },
}, 0.016)
check(#last_qcm_cmds == 1 and approx(last_qcm_cmds[1].val, 4.0), "non move_speed command untouched")
B.remove("speed", "s15")

-- 动画钳制：速度 11.2 > sprint_max 7.0 -> 原版看到 7.0，返回后恢复 11.2
local anim_ctx = {
	state = { mover_state = { move_speed = 11.2 } },
	settings = { character_info = { move_speed_sprint_max = 7.0 } },
}
local ar = CharacterComponent:handle_animation_updates(p1, anim_ctx, 0.016)
check(ar == "anim_ok" and approx(anim_ctx._seen_anim_speed, 7.0) and approx(anim_ctx.state.mover_state.move_speed, 11.2),
	"anim speed clamped to 7.0 during call and restored to 11.2")

-- 原版抛错时也恢复原值
anim_ctx._throw_anim = true
local ok_a = pcall(CharacterComponent.handle_animation_updates, CharacterComponent, p1, anim_ctx, 0.016)
check(not ok_a and approx(anim_ctx.state.mover_state.move_speed, 11.2), "anim speed restored even on error")

-- 缺少 sprint_max 配置时兜底 7.0
local anim_ctx2 = { state = { mover_state = { move_speed = 9.5 } }, settings = {} }
CharacterComponent:handle_animation_updates(p1, anim_ctx2, 0.016)
check(approx(anim_ctx2._seen_anim_speed, 7.0) and approx(anim_ctx2.state.mover_state.move_speed, 9.5),
	"anim clamp fallback 7.0")

-- ============================================================================
-- 测试 3：伤害与护盾结算总线（护甲之后乘、致死/破盾重算、嵌套、抛错出栈、双顺序）
-- ============================================================================
e1._states.health = { hitpoints = 50, max_hitpoints = 100, constitution = 0, armor_min = 20, armor_max = 20 }
e1._states.shield = { shieldpoints = 45, max_shieldpoints = 100, armor_min = 10, armor_max = 10 }
local e2 = {
	_comps = { enemy = true },
	_states = { health = { hitpoints = 100, max_hitpoints = 100, constitution = 0, armor_min = 0, armor_max = 0 } },
}

B.add("damage", "d2x", function(st, victim, data, comp)
	if victim == e1 then return 2.0 end
	if victim == e2 then return 3.0 end
	return 1.0
end)

-- 护甲 20、power 50、倍率 2 -> (50 - 20) * 2 = 60（不是 50*2-20=80），且 50 - 60 <= 0 致死重算为 true！
local dmg_out, hz_out, lethal_out = HealthComponent:command_master(e1, {}, "do_damage", { power = 50 })
check(approx(dmg_out, 60) and hz_out == 1 and lethal_out == true,
	"post-armor damage=60 & lethal recomputed=true, got " .. tostring(dmg_out) .. "/" .. tostring(lethal_out))

-- filter_slave_command 与 command_slave 同样乘 2
local d_fsc = HealthComponent:filter_slave_command(e1, {}, "do_damage", { power = 50 })
local d_cs = HealthComponent:command_slave(e1, {}, "do_damage", { power = 50 })
check(approx(d_fsc, 60) and approx(d_cs, 60), "filter_slave_command and command_slave both scaled to 60")

-- 护盾：armor 10、power 40、倍率 2 -> (40 - 10) * 2 = 60，shieldpoints 45 - 60 <= 0 -> broken=true
local sd, sb = ShieldComponent:command_master(e1, {}, "do_damage", { power = 40 })
check(approx(sd, 60) and sb == true, "shield command_master scaled=60 & broken=true")
local sd2, sb2 = ShieldComponent:filter_slave_command(e1, {}, "do_damage", { power = 40 })
check(approx(sd2, 60) and sb2 == true, "shield filter_slave_command scaled=60 & broken=true")
-- 护盾 power <= 0 保持原版 3 返回值
local s0a, s0b, s0c = ShieldComponent.calculate_damage(e1, 0, false, false, 0, 0, 1)
check(s0a == 0 and s0b == 0 and s0c == false, "shield power<=0 preserves 3 returns")

-- 直接调用 calculate_damage（无栈顶）不受影响
local direct_d, _, direct_l = HealthComponent.calculate_damage(e1, 50, false, false, 0, 0, 1, false)
check(approx(direct_d, 30) and direct_l == false, "direct calculate_damage without stack untouched=30")

-- 抛错后必须出栈，栈清空
local ok_err = pcall(HealthComponent.command_master, HealthComponent, e1, {}, "do_damage", { power = 50, _throw = true })
check(not ok_err and #B._dmg_stack == 0, "health command_master error pops stack cleanly")
local ok_serr = pcall(ShieldComponent.command_master, ShieldComponent, e1, {}, "do_damage", { power = 40, _throw = true })
check(not ok_serr and #B._dmg_stack == 0, "shield command_master error pops stack cleanly")

-- 嵌套：在 e1 的 command_master 中直接调 e2 的 calculate_damage（栈顶不对 -> 不乘），以及嵌套调 e2 的 command_master（乘 e2 自己的 3 倍，退栈后 e1 仍乘 2 倍）
local nested_direct_e2, nested_cm_e2
local d_outer = HealthComponent:command_master(e1, {}, "do_damage", {
	power = 50,
	_nested_fn = function()
		nested_direct_e2 = HealthComponent.calculate_damage(e2, 20, false, false, 0, 0, 1, false)
		nested_cm_e2 = HealthComponent:command_master(e2, {}, "do_damage", { power = 20 })
	end,
})
check(approx(nested_direct_e2, 20), "nested mismatched direct calculate_damage(e2) untouched=20")
check(approx(nested_cm_e2, 60), "nested command_master(e2) gets own 3x=60")
check(approx(d_outer, 60) and #B._dmg_stack == 0, "outer command_master(e1) still gets 2x=60 and stack empty")

-- 验证反序包装（外部模块先包，总线后包）：换一个新 HealthComponent，先由模拟 cmod 包，再让总线补装在外层
HealthComponent = make_health_cls()
local cmod_seen_order = {}
do
	local inner_cm = HealthComponent.command_master
	HealthComponent.command_master = function(self, u, ctx, cmd, data, ...)
		cmod_seen_order[#cmod_seen_order + 1] = "cmod_pre"
		local r1, r2, r3 = inner_cm(self, u, ctx, cmd, data, ...)
		cmod_seen_order[#cmod_seen_order + 1] = "cmod_post"
		return r1, r2, r3
	end
end
B.install_hooks()
local rev_d = HealthComponent:command_master(e1, {}, "do_damage", { power = 50 })
check(approx(rev_d, 60) and #B._dmg_stack == 0 and cmod_seen_order[1] == "cmod_pre" and cmod_seen_order[2] == "cmod_post",
	"reverse wrap order (bus outer, cmod inner) works identically")

B.remove("damage", "d2x")

-- ============================================================================
-- 测试 4：血量安全总线（主从同步、不限 is_server、防重乘、外部改基准、迁移防重乘、32000/500000 钳制+DR、负血、还原）
-- ============================================================================
local hp_m_p = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, health_info = { health = 100 }, constitution = -50 }
local hp_m_e = { hitpoints = 200, hitpoints_real = 200, max_hitpoints = 200, constitution = 0 }
local hp_s_e = { hitpoints = 200, max_hitpoints = 200, constitution = 0 }
local hp_s_remote = { hitpoints = 150, max_hitpoints = 200, constitution = 0 } -- 仅从端怪
local hp_m_big = { hitpoints = 20000, hitpoints_real = 20000, max_hitpoints = 20000, constitution = 0 }
local hp_m_boss = { hitpoints = 250000, hitpoints_real = 250000, max_hitpoints = 250000, constitution = 0 }
local hp_m_down = { hitpoints = -20, hitpoints_real = -20, max_hitpoints = 100, health_info = { health = 100 }, constitution = -50 }
local hp_m_mig = { hitpoints = 600, hitpoints_real = 600, max_hitpoints = 600, constitution = 0 } -- 模拟迁移后已有 3x 血但无标记

local p_down = { _comps = { character = true }, _owned = true }
local e_host = { _comps = { enemy = true } }
local e_remote = { _comps = { enemy = true } }
local e_big = { _comps = { enemy = true }, _states = { health = hp_m_big } }
local e_boss = {
	_comps = { enemy = true },
	_data = { settings_path = "characters/bug_boss/bug_boss" },
	_settings = { enemy_info = { enemy_name = "bug_boss" } },
	_states = { health = hp_m_boss },
}
local e_mig = {
	_comps = { enemy = true },
	_settings = { health_info = { health = 200 } },
}

local sample_u1 = {}
local sample_u2 = {}
local sample_u3 = {}
local hud_reg_calls, hud_unreg_calls = 0, 0
local hud_cb = nil
local function make_hud()
	return {
		register_plugin = function(self, cb)
			hud_reg_calls = hud_reg_calls + 1
			hud_cb = cb
			return "hid_" .. hud_reg_calls
		end,
		unregister_plugin = function(self, id)
			hud_unreg_calls = hud_unreg_calls + 1
			if hud_cb then hud_cb = nil end
		end,
	}
end

local sample_spawned = 3
local sample_map = {
	[sample_u1] = { state = { enabled = false } },
	[sample_u2] = { state = { enabled = true } },
	[sample_u3] = { state = { enabled = false } },
}

local function make_state(gl_obj, is_srv)
	return {
		is_server = is_srv,
		generated_level = gl_obj,
		hud = make_hud(),
		players = {
			{ player_go = { exists = function() return true end, get = function() return p1 end } },
			{ player_go = { exists = function() return true end, get = function() return p_down end } },
		},
		get_num_spawned_research_samples = function() return sample_spawned end,
		entity_manager = {
			components = { health = {} },
			component_name_to_contexts = {
				health = {
					master = {
						[p1] = { state = hp_m_p },
						[p_down] = { state = hp_m_down },
						[e_host] = { state = hp_m_e },
						[e_big] = { state = hp_m_big },
						[e_boss] = { state = hp_m_boss },
						[e_mig] = { state = hp_m_mig },
					},
					slave = {
						[e_host] = { state = hp_s_e },
						[e_remote] = { state = hp_s_remote },
						[e_big] = { state = hp_m_big },
						[e_boss] = { state = hp_m_boss },
					},
				},
			},
			has_entities = function(self, name)
				if name == "research_sample_pickup" then return sample_spawned > 0 end
				return true
			end,
			get_slave_entities = function(self, name)
				if name == "enemy" then
					return { [e_host] = true, [e_remote] = true, [e_big] = true, [e_boss] = true, [e_mig] = true }
				elseif name == "research_sample_pickup" then
					return sample_map
				end
				return {}
			end,
		},
	}
end

-- 注意这里设 is_server = false（模拟客机），验证去掉 is_server 限制后主/从怪都生效！
cur_state_name = "game"
cur_state = make_state({ id = "level_1" }, false)

check(B.hp_cap(p1) == math.huge, "hp_cap player = math.huge")
check(B.hp_cap(e_big) == 32000, "hp_cap normal enemy = 32000")
check(B.hp_cap(e_boss) == 500000, "hp_cap boss = 500000")

local want_hp_mult = 3.0
B.add("hp", "h_test", function(st, u) return want_hp_mult end)

-- 连跑 10 次 scan_hp：绝不重复乘！
for _ = 1, 10 do
	B.scan_hp(cur_state)
end
check(hp_m_p.max_hitpoints == 300 and hp_m_p.hitpoints == 300, "player master hp scaled 100->300")
check(hp_m_e.max_hitpoints == 600 and hp_m_e.hitpoints == 600 and hp_s_e.max_hitpoints == 600,
	"client-owned enemy master+slave scaled to 600 (no is_server restriction)")
check(hp_s_remote.max_hitpoints == 600 and hp_s_remote.hitpoints == 150,
	"remote slave enemy: max_hitpoints=600, hitpoints untouched=150")
check(hp_m_down.max_hitpoints == 300 and hp_m_down.hitpoints == -20 and hp_m_down.hitpoints_real == -20,
	"downed negative hp: only max_hitpoints updated, hp stays -20")
check(hp_m_mig.max_hitpoints == 600, "migrated enemy already at 200*3=600 not multiplied twice")

-- 普通怪 20000 * 3 = 60000 -> 钳到 32000，且 bus_hp_cap 产生 32000/60000 减伤
check(hp_m_big.max_hitpoints == 32000, "normal enemy capped at 32000")
check(approx(hp_m_big._hb_bus_hp_dr, 32000 / 60000), "normal enemy overflow DR = 32000/60000")
local cap_dmg = HealthComponent:command_master(e_big, {}, "do_damage", { power = 600 })
check(approx(cap_dmg, 600 * (32000 / 60000)), "bus_hp_cap reduces incoming damage proportionally: " .. tostring(cap_dmg))

-- Boss 250000 * 3 = 750000 -> 钳到 500000，产生 500000/750000 减伤
check(hp_m_boss.max_hitpoints == 500000 and approx(hp_m_boss._hb_bus_hp_dr, 500000 / 750000),
	"boss capped at 500000 with DR=2/3")

-- 外部改写 max_hitpoints（模拟 EnemyParamsMod 改成 500）：换基准后 500 * 3 = 1500
hp_m_e.max_hitpoints = 500
hp_m_e.hitpoints = 500
hp_m_e.hitpoints_real = 500
B.scan_hp(cur_state)
check(hp_m_e.max_hitpoints == 1500 and hp_m_e._hb_bus_hp_base == 500, "external rewrite updates base to 500 -> 1500")

-- 倍率回到 1：全部放回原基准值
want_hp_mult = 1.0
B.scan_hp(cur_state)
check(hp_m_p.max_hitpoints == 100 and hp_m_p.hitpoints == 100, "player restored to 100 when mult=1")
check(hp_m_e.max_hitpoints == 500 and hp_m_e.hitpoints == 500 and hp_s_e.max_hitpoints == 500, "enemy restored to new base 500")
check(hp_s_remote.max_hitpoints == 200 and hp_s_remote.hitpoints == 150, "remote slave restored to 200, hp untouched")
check(hp_m_big.max_hitpoints == 20000 and hp_m_big._hb_bus_hp_dr == nil, "capped enemy restored to 20000 & DR cleared")
check(hp_m_down.max_hitpoints == 100 and hp_m_down.hitpoints == -20, "downed restored max=100, hp stays -20")

-- 下限测试：10 血 * 0.1 = 1
local hp_tiny = { hitpoints = 10, hitpoints_real = 10, max_hitpoints = 10, constitution = 0 }
local e_tiny = { _comps = { enemy = true } }
cur_state.entity_manager.component_name_to_contexts.health.master[e_tiny] = { state = hp_tiny }
B.apply_unit_hp(cur_state, e_tiny, 0.1)
check(hp_tiny.max_hitpoints == 1 and hp_tiny.hitpoints == 1, "min max_hitpoints floor is 1")
B.restore_hp_all(cur_state)
check(hp_tiny.max_hitpoints == 10, "restore_hp_all restores tiny enemy to 10")
B.remove("hp", "h_test")

-- ============================================================================
-- 测试 5 & 6：HUD 统一排布 + 周期计时器 / 预警 + 换局清零
-- ============================================================================
-- 切到新局，且设 is_server = true 测试房主计时器
cur_state = make_state({ id = "level_2" }, true)
hud_reg_calls, hud_unreg_calls = 0, 0

B.hud_add("p_late", 200, function() return { { "LINE_200", Color(255, 255, 255, 255) } } end)
B.hud_add("p_early", 50, function() return { { "LINE_50", Color(255, 255, 255, 255) } } end)

local t1_calls, t2_calls, t_paused_calls, t_host_calls = {}, {}, 0, 0
local t_pause_active = false
B.every("ev1", 10, function(st, n) t1_calls[#t1_calls + 1] = n end, {
	first = 4,
	warn = 3,
	warn_text = function(n) return "WAVE#" .. tostring(n) end,
})
B.every("ev_paused", 2, function() t_paused_calls = t_paused_calls + 1 end, {
	active_fn = function() return t_pause_active end,
})
B.every("ev_host", 5, function() t_host_calls = t_host_calls + 1 end, { host_only = true })
B.every("ev_err", 3, function() error("timer_err") end)
B.every("ev_cancel", 2, function() t2_calls[#t2_calls + 1] = 1 end)
B.cancel("ev_cancel")

-- 推进 2.5 秒：ev1 距首次(4s)还剩 1.5s <= warn(3s)，应出预警行；HUD 只注册一次
WorldManager:update(1.0)
WorldManager:update(1.5)
check(approx(B.mission_time(), 2.5), "mission_time = 2.5s")
check(hud_reg_calls == 1, "HUD registered exactly once")
check(t_paused_calls == 0 and #t2_calls == 0 and #t1_calls == 0, "paused/cancelled/not-due timers did not fire")

-- 触发一次 HUD 绘制，验证排序：50 -> 200 -> 900(预警)
local drawn = {}
local fake_gui = {
	current_font = "orig_font",
	ui_scale_user = 1,
	move = function() end,
	set_ignore_position_scale = function() end,
	set_current_font = function(self, f) self.current_font = f end,
	text = function(self, txt, pos, col) drawn[#drawn + 1] = { txt = txt, y = pos.y } end,
}
hud_cb(fake_gui, 0.016)
check(#drawn == 3, "HUD drew 3 lines, got " .. tostring(#drawn))
check(drawn[1].txt == "LINE_50" and drawn[2].txt == "LINE_200" and drawn[3].txt == "WAVE#1  1.5s",
	"HUD order 50 -> 200 -> 900 warn exact: " .. tostring(drawn[1] and drawn[1].txt) .. " / " .. tostring(drawn[2] and drawn[2].txt) .. " / " .. tostring(drawn[3] and drawn[3].txt))
check(drawn[1].y == 160 and drawn[2].y == 184 and drawn[3].y == 208, "HUD y coords 160/184/208")
check(fake_gui.current_font == "orig_font", "HUD restores previous font")

-- 再推 3.0 秒（总 5.5s）：ev1 首次(4s)触发 n=1，ev_host(5s)触发 1 次，ev_err 抛错但不阻塞别人
WorldManager:update(3.0)
check(#t1_calls == 1 and t1_calls[1] == 1, "ev1 fired first at 4s with n=1")
check(t_host_calls == 1, "ev_host fired on host")

-- 恢复 ev_paused 并再推 9.0 秒（总 14.5s）：ev1 第二次(14s)触发 n=2，ev_paused 推进 9s 触发 4 次，ev_host 在 10s 触发第 2 次
t_pause_active = true
WorldManager:update(9.0)
check(#t1_calls == 2 and t1_calls[2] == 2, "ev1 fired second at 14s with n=2")
check(t_paused_calls == 4, "ev_paused fired 4 times after unpaused, got " .. tostring(t_paused_calls))
check(t_host_calls == 2, "ev_host fired twice by 14.5s, got " .. tostring(t_host_calls))

-- 换局（新 generated_level）：注销旧 HUD、注册新 HUD、mission_time 和计时器累计清零，注册保留
-- 同时测试客机（is_server == false）不触发 host_only
cur_state = make_state({ id = "level_3" }, false)
WorldManager:update(5.5)
check(hud_unreg_calls == 1 and hud_reg_calls == 2, "level change unregisters old HUD and registers new HUD")
check(approx(B.mission_time(), 5.5), "mission_time reset on level change")
check(#t1_calls == 3 and t1_calls[3] == 1, "ev1 count reset to 1 on new level (registration kept)")
check(t_host_calls == 2, "ev_host skipped on client (is_server=false)")

-- 单人（is_server == nil）触发 host_only
cur_state = make_state({ id = "level_4" }, nil)
WorldManager:update(5.5)
check(t_host_calls == 3, "ev_host fires in solo (is_server=nil)")

-- StateGame.on_exit 清零
StateGame:on_exit()
check(sg_exit_calls == 1 and B.mission_time() == 0, "StateGame.on_exit resets bus session")

B.hud_remove("p_early")
B.hud_remove("p_late")
for _, k in ipairs({ "ev1", "ev_paused", "ev_host", "ev_err" }) do B.cancel(k) end

-- ============================================================================
-- 测试 7：全队样本计数（含同帧缓存与无样本关）
-- ============================================================================
cur_state = make_state({ id = "level_samples" }, true)
WorldManager:update(0.016)
local pk, sp = B.samples(cur_state)
check(pk == 2 and sp == 3, "samples counted 2/3, got " .. tostring(pk) .. "/" .. tostring(sp))
-- 同帧修改数据验证缓存命中
sample_map[sample_u2].state.enabled = false
local pk_cached, sp_cached = B.samples(cur_state)
check(pk_cached == 2 and sp_cached == 3, "samples cached within same frame")
-- 下一帧刷新
WorldManager:update(0.016)
local pk2, sp2 = B.samples(cur_state)
check(pk2 == 3 and sp2 == 3, "samples refreshed next frame -> 3/3")
-- 无样本关返回 0, 0
sample_spawned = 0
WorldManager:update(0.016)
local pk0, sp0 = B.samples(cur_state)
check(pk0 == 0 and sp0 == 0, "no-sample mission returns 0, 0")

-- ============================================================================
-- 测试 8：K01 接线（通过 custom_modifiers.lua 验证 4 项滑条 + 布尔正则 + 固定锁血忽略）
-- ============================================================================
Quaternion = setmetatable({ identity = function() return { 0, 0, 0, 1 } end }, { __call = function() return { 0, 0, 0, 1 } end })
StatusTemplateSettings = {}
dofile("mod/src/custom_modifiers.lua")

local r_k01 = CustomModifiersMod.apply_mods("k01_hp_mode=mult;k01_hp_mult=0.3;k01_dmg_out=2;k01_dmg_in=0.75;k01_move=1.4;k01_test_on=1;k01_other_on=0")
check(r_k01 == "ok:n=7", "apply_mods parses k01 fields: " .. tostring(r_k01))
check(CustomModifiersMod.param("k01_test_on", false) == true and CustomModifiersMod.param("k01_other_on", true) == false,
	"parse_kv parses ^k%d%d_.*_on$ as boolean")

local prof_k01 = CustomModifiersMod.resolve_profile(cur_state, p1)
check(approx(prof_k01.hp_mult, 0.3) and approx(prof_k01.dmg_mult, 2.0) and approx(prof_k01.dmg_taken, 0.75) and approx(prof_k01.speed_mult, 1.4),
	"K01 resolve_profile applies hp/dmg_out/dmg_in/move")
check(approx(B.speed_mult(cur_state, p1), 1.4), "K01 speed flows through HellBoxBus")
check(approx(B.hp_mult(cur_state, p1), 0.3), "K01 hp_mult flows through HellBoxBus")
-- 验证伤害通过总线（护甲后乘算）：p1 打 e1（护甲 20，power 50）-> (50-20)*2 = 60
e1._states.health = { hitpoints = 100, max_hitpoints = 100, constitution = 0, armor_min = 20, armor_max = 20 }
local d_k01_out = HealthComponent:command_master(e1, {}, "do_damage", { power = 50, owner_unit = p1 })
check(approx(d_k01_out, 60), "K01 dmg_out=2 applies post-armor via HellBoxBus: " .. tostring(d_k01_out))
-- 潜兵挨打：e1 打 p1（护甲 10，power 50）-> (50-10)*0.75 = 30
p1._states.health = { hitpoints = 100, max_hitpoints = 100, constitution = -50, armor_min = 10, armor_max = 10 }
local d_k01_in = HealthComponent:command_master(p1, {}, "do_damage", { power = 50, owner_unit = e1 })
check(approx(d_k01_in, 30), "K01 dmg_in=0.75 applies post-armor via HellBoxBus: " .. tostring(d_k01_in))
-- 批次 2：固定锁血模式生效（1/100 = 0.01，下限放宽至 0.005；原批次 1 此条期望 1.0）
CustomModifiersMod.apply_mods("k01_hp_mode=fixed;k01_hp_fixed=1;k01_hp_mult=0.3")
check(approx(CustomModifiersMod.resolve_profile(cur_state, p1).hp_mult, 0.01), "K01 fixed mode hp_fixed=1 -> 0.01")
check(approx(B.hp_mult(cur_state, p1), 0.01), "HellBoxBus hp_mult floor allows 0.01 (down to 0.005)")
CustomModifiersMod.apply_mods("k01_hp_mode=mult;k01_hp_mult=0.10")
check(approx(CustomModifiersMod.resolve_profile(cur_state, p1).hp_mult, 0.10), "K01 hp_mult floor stays 0.10 in mult mode")

-- ============================================================================
-- 测试 9（批次 2）：B.on_tick / B.on_reset / hp_mult 0.005 下限 / 动画钳制读 orig_value
-- ============================================================================
do
	local seq = {}
	B.on_tick("t_a", function(st, dt) seq[#seq + 1] = "a:" .. tostring(dt) end)
	B.on_tick("t_b", function(st, dt) seq[#seq + 1] = "b_old" end)
	B.on_tick("t_b", function(st, dt) seq[#seq + 1] = "b:" .. tostring(dt) end)
	B.on_tick("t_err", function() error("tick_cb_boom") end)
	B.on_tick("t_c", function(st, dt) seq[#seq + 1] = "c" end)

	local reset_log = {}
	B.on_reset("r_1", function(in_exit) reset_log[#reset_log + 1] = "r1:" .. tostring(in_exit) end)
	B.on_reset("r_2", function(in_exit) reset_log[#reset_log + 1] = "r2:" .. tostring(in_exit) end)

	-- 没有对局 state 时不调 on_tick
	local saved_name, saved_state = cur_state_name, cur_state
	cur_state_name = "menu"
	cur_state = nil
	seq = {}
	WorldManager:update(0.25)
	check(#seq == 0, "on_tick not called when no game state")
	check(#reset_log >= 2 and reset_log[1] == "r1:true" and reset_log[2] == "r2:true",
		"on_reset fired in order on leaving game state")

	-- 回到对局：按注册顺序调用、同 id 覆盖保持顺序、错误不阻断后续回调
	cur_state_name = saved_name
	cur_state = make_state({ id = "level_on_tick" }, true)
	reset_log = {}
	seq = {}
	WorldManager:update(0.5)
	check(#reset_log == 2 and reset_log[1] == "r1:false" and reset_log[2] == "r2:false",
		"on_reset fired with in_exit=false on new level")
	check(#seq == 3 and seq[1] == "a:0.5" and seq[2] == "b:0.5" and seq[3] == "c",
		"on_tick fires in registration order with overwrite & error isolation: " .. table.concat(seq, ","))

	B.on_tick("t_a", nil)
	B.on_tick("t_b", nil)
	B.on_tick("t_err", nil)
	B.on_tick("t_c", nil)
	B.on_reset("r_1", nil)
	B.on_reset("r_2", nil)

	-- hp_mult 0.005 下限测试
	B.add("hp", "tiny_floor", function() return 0.001 end)
	check(approx(B.hp_mult(cur_state, p1), 0.005), "B.hp_mult floor clamped to 0.005")
	B.remove("hp", "tiny_floor")

	-- 动画钳制优先使用 HellBoxControls.orig_value（即使 sprint_max 被临时换大也按原值 7.0 钳制）
	local saved_ctl = rawget(_G, "HellBoxControls")
	local ci_tmp = { move_speed_sprint_max = 14.0 }
	HellBoxControls = {
		orig_value = function(tbl, key)
			if tbl == ci_tmp and key == "move_speed_sprint_max" then return 7.0 end
			return tbl[key]
		end,
	}
	local anim_ctx3 = {
		state = { mover_state = { move_speed = 11.0 } },
		settings = { character_info = ci_tmp },
	}
	CharacterComponent:handle_animation_updates(p1, anim_ctx3, 0.016)
	check(approx(anim_ctx3._seen_anim_speed, 7.0) and approx(anim_ctx3.state.mover_state.move_speed, 11.0),
		"anim clamp uses HellBoxControls.orig_value=7.0 instead of overridden 14.0")
	-- 批次 2 C 部分：speed 显式返回 0 时 mover move_speed 拦截为 0，非零小正数仍钳制在 0.2
	CustomModifiersMod.apply_mods("reset")
	B.add("speed", "stand_zero", function() return 0 end)
	B.add("speed", "boost_pos", function() return 2.0 end)
	last_qcm_cmds = {}
	CharacterComponent:update_masters({ [p1] = { comp = "mover", cmd = "move_speed", val = 6.0 } }, 0.016)
	check(#last_qcm_cmds == 1 and approx(last_qcm_cmds[1].val, 0.0),
		"speed=0 overrides positive boost and sends move_speed=0 to mover")
	B.remove("speed", "stand_zero")
	B.remove("speed", "boost_pos")
	B.add("speed", "tiny_slow", function() return 0.02 end)
	last_qcm_cmds = {}
	CharacterComponent:update_masters({ [p1] = { comp = "mover", cmd = "move_speed", val = 5.0 } }, 0.016)
	check(#last_qcm_cmds == 1 and approx(last_qcm_cmds[1].val, 1.0),
		"positive small speed 0.02 still clamps to 0.2 (5*0.2=1.0)")
	B.remove("speed", "tiny_slow")

	HellBoxControls = saved_ctl
	cur_state = saved_state
end

-- ============================================================================
-- 测试 10：PlayerParamsMod 无敌模式（远端友伤 request_do_damage + 载具爆毁 set_hitpoints(-100) 兜底）
-- ============================================================================
do
	local qcm_log = {}
	local saved_ea_qcm = EntityAux.queue_command_master
	local saved_state_t10 = cur_state
	cur_state = { players = {} }
	EntityAux.queue_command_master = function(u, comp, cmd, val)
		qcm_log[#qcm_log + 1] = { u = u, comp = comp, cmd = cmd, val = val }
	end
	assert(loadfile("mod/src/player_params.lua"))()
	check(type(PlayerParamsMod) == "table" and type(PlayerParamsMod.apply) == "function", "player_params.lua loaded")

	-- 真无敌：拦截本机 do_damage、远端友伤 request_do_damage 与致命 set_hitpoints(-100)
	PlayerParamsMod.apply("god=true;common=")
	local hs_own = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, constitution = -100, invincible = false }
	local ent_own = { state = hs_own }
	p1._states.health = hs_own

	-- 1) 远端队友发来 1800 伤 request_do_damage（联机友伤通道）
	local req_data = { owner_unit = e1, damage_hitpoints = 1800 }
	HealthComponent:command_master(p1, ent_own, "request_do_damage", req_data)
	check(req_data._seen_invincible == true, "god=true sets invincible=true during request_do_damage")
	check(hs_own.invincible == false, "god=true restores invincible=false after request_do_damage")
	check(hs_own.hitpoints_real == 100, "god=true blocks remote friendly-fire request_do_damage (hp stays 100, got " .. tostring(hs_own.hitpoints_real) .. ")")

	-- 2) 普通 do_damage 同样不掉血且还原原有 invincible=true（不破坏撤离无敌）
	hs_own.invincible = true
	local dd_data = { power = 500, owner_unit = e1 }
	HealthComponent:command_master(p1, ent_own, "do_damage", dd_data)
	check(dd_data._seen_invincible == true and hs_own.invincible == true and hs_own.hitpoints_real == 100,
		"god=true preserves pre-existing invincible=true on do_damage")
	hs_own.invincible = false

	-- 3) 载具爆毁/非伤害直杀 set_hitpoints(-100) 与表形式 { new_hitpoints = -101 } 均被拦截
	HealthComponent:command_master(p1, ent_own, "set_hitpoints", -100)
	check(hs_own.hitpoints_real == 100, "god=true aborts lethal set_hitpoints(-100)")
	HealthComponent:command_master(p1, ent_own, "set_hitpoints", { new_hitpoints = -101 })
	check(hs_own.hitpoints_real == 100, "god=true aborts lethal table set_hitpoints(-101)")

	-- 4) 正数 set_hitpoints（改上限/补血）正常放行
	HealthComponent:command_master(p1, ent_own, "set_hitpoints", 150)
	check(hs_own.hitpoints_real == 150, "god=true allows positive set_hitpoints(150)")
	hs_own.hitpoints_real = 100

	-- 5) 远端非本机潜兵不受影响
	local p_rem = { _comps = { character = true }, _owned = false, _states = {}, _mstates = {} }
	local hs_rem = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, constitution = -100, invincible = false }
	p_rem._states.health = hs_rem
	HealthComponent:command_master(p_rem, { state = hs_rem }, "request_do_damage", { owner_unit = p1, damage_hitpoints = 40 })
	check(hs_rem.hitpoints_real == 60, "god=true does not protect remote non-owned player")

	-- 6) 加血无敌：远端非致命 request_do_damage 后立即排 set_hitpoints(max_hitpoints)
	PlayerParamsMod.apply("god=heal;common=")
	qcm_log = {}
	hs_own.hitpoints_real = 100
	HealthComponent:command_master(p1, ent_own, "request_do_damage", { owner_unit = e1, damage_hitpoints = 40 })
	check(hs_own.hitpoints_real == 60, "god=heal lets damage apply then heals via queue_command_master")
	check(#qcm_log == 1 and qcm_log[1].cmd == "set_hitpoints" and qcm_log[1].val == 100,
		"god=heal queues set_hitpoints(max_hitpoints) after request_do_damage")

	PlayerParamsMod.apply("reset")
	EntityAux.queue_command_master = saved_ea_qcm
	cur_state = saved_state_t10
end

print(string.format("HELLBOX_BUS_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
