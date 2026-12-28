-- 离线校验：HellBox 控件游戏侧（mod/src/hellbox_controls.lua + mod/src/hellbox_controls_action.lua + mod/src/hellbox_jump_fix.lua）
-- 覆盖公共工具 + K01～K05 全保留元素 + 156 独立鱼跃速度
-- 用法：luajit.exe tools/hellbox_controls_check.lua（在仓库根目录跑，不碰游戏、不写磁盘）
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

-- ============================================================================
-- 公共假环境（屏蔽真实 APPDATA）
-- ============================================================================
os.getenv = function() return nil end
local SIM_TIME = 10.0
Application = {
	time_since_launch = function() return SIM_TIME end,
}

local CTL_LOGS = {}
function HellBoxLog(src, msg, lvl)
	CTL_LOGS[#CTL_LOGS + 1] = { src = src, msg = msg, lvl = lvl }
end

local bit = require("bit")
BitAux = {
	is_bit_set = function(mask, idx)
		return bit.band(mask, bit.lshift(1, idx - 1)) ~= 0
	end,
	modify_bit = function(mask, idx, on)
		local b = bit.lshift(1, idx - 1)
		if on then return bit.bor(mask, b) else return bit.band(mask, bit.bnot(b)) end
	end,
}

math.clamp = function(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end
math.lerp = function(a, b, t) return a + (b - a) * t end
math.wrap_angle = function(a)
	local two_pi = math.pi * 2
	return (a + math.pi) % two_pi - math.pi
end

Vector3 = setmetatable({
	zero = function() return { x = 0, y = 0, z = 0 } end,
	up = function() return { x = 0, y = 0, z = 1 } end,
	distance = function(a, b)
		local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
		return math.sqrt(dx * dx + dy * dy)
	end,
}, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })
Quaternion = setmetatable({ identity = function() return { 0, 0, 0, 1 } end }, { __call = function() return { 0, 0, 0, 1 } end })
Color = function(a, r, g, b) return { a = a, r = r, g = g, b = b } end
StatusTemplateSettings = {}

local PLAY_BLOCKED = false
HellBoxAlive = {
	_on = true,
	on = function() return HellBoxAlive._on end,
	off = function() return not HellBoxAlive._on end,
}
HellBoxRoomGate = {
	plain_guest = function() return false end,
	play_blocked = function() return PLAY_BLOCKED end,
}

Unit = {
	alive = function(u) return type(u) == "table" and u._alive ~= false end,
	get_data = function(u, k) return u and u._data and u._data[k] end,
	world_position = function(u) return { x = u.x or 0, y = u.y or 0, z = 0 } end,
}

LuaSettingsManager = {
	get_settings_by_unit = function(self, u) return u and u._settings or nil end,
}

local CMD_LOG = {}
local cur_state = nil
local cur_state_name = "menu"

-- 模拟 HealthComponent 原版命令执行（armor / enable_damage_zone / disable_damage_zone）与 get_damage_zone / calculate_damage
local function exec_health_cmd(is_master, u, cmd, arg)
	CMD_LOG[#CMD_LOG + 1] = { side = is_master and "master" or "slave", u = u, comp = "health", cmd = cmd, arg = arg }
	if not cur_state then return end
	local hgrp = cur_state.entity_manager.component_name_to_contexts.health
	local ctx = is_master and hgrp.master[u] or hgrp.slave[u]
	if not ctx or not ctx.state then return end
	local hs = ctx.state
	if cmd == "armor" and type(arg) == "table" then
		hs.armor_min = arg.armor_min
		hs.armor_max = arg.armor_max
	elseif cmd == "enable_damage_zone" and is_master then
		hs.enabled_damage_zones = BitAux.modify_bit(hs.enabled_damage_zones, arg, true)
		-- 模拟引擎网络同步 enabled_damage_zones 到 slave
		local sctx = hgrp.slave[u]
		if sctx and sctx.state then sctx.state.enabled_damage_zones = hs.enabled_damage_zones end
	elseif cmd == "disable_damage_zone" and is_master then
		hs.enabled_damage_zones = BitAux.modify_bit(hs.enabled_damage_zones, arg, false)
		local sctx = hgrp.slave[u]
		if sctx and sctx.state then sctx.state.enabled_damage_zones = hs.enabled_damage_zones end
	end
end

EntityAux = {
	has_component = function(u, c) return type(u) == "table" and u._comps and u._comps[c] == true end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
	state = function(u, c)
		if cur_state and c == "health" then
			local sctx = cur_state.entity_manager.component_name_to_contexts.health.slave[u]
			if sctx then return sctx.state end
		end
		return type(u) == "table" and u._states and u._states[c] or nil
	end,
	state_master = function(u, c)
		if cur_state and c == "health" then
			local mctx = cur_state.entity_manager.component_name_to_contexts.health.master[u]
			if mctx then return mctx.state end
		end
		return type(u) == "table" and u._mstates and u._mstates[c] or nil
	end,
	has_component_master = function(u, c)
		return EntityAux.state_master(u, c) ~= nil
	end,
	queue_command_master = function(u, comp, cmd, arg)
		if comp == "health" then exec_health_cmd(true, u, cmd, arg) end
	end,
	queue_command_slave = function(u, comp, cmd, arg)
		if comp == "health" then exec_health_cmd(false, u, cmd, arg) end
	end,
}

-- 原版 HealthComponent.get_damage_zone & calculate_damage 复现（用于真测龟壳正面/背后判定）
HealthComponent = {
	get_damage_zone = function(hs, angle_hit)
		local a
		local hit_idx = 0
		for i, z in ipairs(hs.damage_zones) do
			if BitAux.is_bit_set(hs.enabled_damage_zones, i) then
				if z.max > math.pi and angle_hit <= z.min then
					a = angle_hit + math.pi * 2
				else
					a = angle_hit
				end
				if a > z.min and a <= z.max then
					hit_idx = i
					break
				end
			end
		end
		return hs.damage_zones[hit_idx], hit_idx
	end,
	calculate_damage = function(u, power, armorignore, armorpiercing, angle_incidence, angle_hit, delta_time, ignore_armor)
		local hs = EntityAux.state(u, "health")
		if power <= 0 then return 0, 0, false end
		local zone, zidx = HealthComponent.get_damage_zone(hs, angle_hit or 0)
		local t = math.clamp((angle_incidence or 0) * 2 / math.pi, 0, 1)
		local armor = 0
		if not armorignore and not ignore_armor then
			if zone ~= nil and zone.armor_min ~= nil and zone.armor_max ~= nil then
				armor = math.lerp(zone.armor_min, zone.armor_max, t)
			else
				armor = math.lerp(hs.armor_min, hs.armor_max, t)
			end
			if armorpiercing then armor = math.max(0, armor - 15) end
		end
		local dmg = math.max((power - armor) * (delta_time or 1), 0)
		local lethal = hs.hitpoints - dmg <= hs.constitution
		return dmg, zidx, lethal
	end,
	command_master = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			return HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
		end
	end,
	filter_slave_command = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			return HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
		end
	end,
	command_slave = function(self, u, ctx, cmd, data)
		if cmd == "do_damage" then
			return HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence, data.angle_hit, data.delta_time, data.ignore_armor)
		end
	end,
}

WorldManager = { update = function(self, dt) end }
StateGame = { on_exit = function(self) end }
Boot = {
	state_machine = {
		get_current_state_name = function() return cur_state_name end,
		get_current_state = function() return cur_state end,
	},
}

-- CharacterStateDodge 桩（测试 pid 156 独立鱼跃速度）
CharacterStateDodge = {
	on_enter = function(unit, ctx)
		ctx.state.wanted_move_speed = 10
	end,
	update = function() end,
}

-- 顺序加载：hellbox_bus -> custom_modifiers -> hellbox_controls -> hellbox_controls_action（此时 CharacterComponent 尚未定义，验证延迟补装）
dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")
dofile("mod/src/hellbox_controls.lua")
dofile("mod/src/hellbox_controls_action.lua")

local B = HellBoxBus
local C = HellBoxControls
check(type(C) == "table" and C.version == 1, "HellBoxControls loaded with version=1")

-- ============================================================================
-- 测试 1：with_overrides 换 / 还原 / 抛错还原 / 两层嵌套还原成真原值 / nil 键 / orig_value
-- ============================================================================
do
	local tbl = { a = 1, b = 2, keep = 99 }
	local seen_a, seen_b, seen_orig_a, seen_nil
	local r1, r2 = C.with_overrides(tbl, { a = 10, b = 20, extra = 77 }, function(x)
		seen_a = tbl.a
		seen_b = tbl.b
		seen_orig_a = C.orig_value(tbl, "a")
		seen_nil = C.orig_value(tbl, "extra")
		return x * 2, "ok"
	end, 21)
	check(r1 == 42 and r2 == "ok", "with_overrides forwards return values")
	check(seen_a == 10 and seen_b == 20 and seen_orig_a == 1 and seen_nil == nil, "with_overrides swaps & orig_value reads true original")
	check(tbl.a == 1 and tbl.b == 2 and tbl.extra == nil and tbl.keep == 99, "with_overrides restores all keys including nil")
	check(next(C._orig_stack) == nil, "_orig_stack empty after exit")

	-- 抛错仍还原并把原错误交回
	local ok_e, err_e = pcall(C.with_overrides, tbl, { a = 123 }, function()
		check(tbl.a == 123, "override active before error")
		error("boom_ov")
	end)
	check(not ok_e and tostring(err_e):find("boom_ov", 1, true) ~= nil, "with_overrides rethrows error")
	check(tbl.a == 1 and next(C._orig_stack) == nil, "with_overrides restores & cleans stack on error")

	-- 两层嵌套（同一张表、重叠键）：内层 orig_value 仍为真原值，退出后还原外层，外层退出后还原真原值
	local outer_seen_after_inner, inner_seen_orig_a, inner_seen_a
	C.with_overrides(tbl, { a = 100, b = 200 }, function()
		C.with_overrides(tbl, { a = 999 }, function()
			inner_seen_a = tbl.a
			inner_seen_orig_a = C.orig_value(tbl, "a")
		end)
		outer_seen_after_inner = tbl.a
	end)
	check(inner_seen_a == 999 and inner_seen_orig_a == 1, "nested inner sees 999 and orig_value==1")
	check(outer_seen_after_inner == 100, "after inner exits, outer override 100 restored")
	check(tbl.a == 1 and tbl.b == 2 and next(C._orig_stack) == nil, "after outer exits, true originals 1/2 restored")

	-- 两层嵌套内层抛错：两层都还原成真原值
	local ok_ne = pcall(C.with_overrides, tbl, { a = 100 }, function()
		C.with_overrides(tbl, { a = 999, b = 888 }, function()
			error("inner_boom")
		end)
	end)
	check(not ok_ne and tbl.a == 1 and tbl.b == 2 and next(C._orig_stack) == nil,
		"nested error restores true originals 1/2 & cleans stack")
end

-- ============================================================================
-- 构造测试对局（主端潜兵 p1 普通 0/35、主端潜兵 p_heavy 重甲天赋 15/100、远端潜兵 p_remote 仅从端 0/35）
-- ============================================================================
local function make_sh32_zones()
	local lo = math.wrap_angle(math.rad(-60))
	local hi = math.wrap_angle(math.rad(60))
	return {
		{ min = lo, max = hi, event = "damage_projected_shield", armor_min = 20, armor_max = 400, disabled = true },
		{ min = lo, max = hi, event = "damage_projected_shield", armor_min = 30, armor_max = 600, disabled = true },
	}
end

local function make_health_state(hp, amin, amax)
	return {
		hitpoints = hp,
		hitpoints_real = hp,
		max_hitpoints = hp,
		constitution = -100,
		health_info = { health = hp, armor_min = 0, armor_max = 35 },
		armor_min = amin,
		armor_max = amax,
		damage_zones = make_sh32_zones(),
		enabled_damage_zones = 252, -- 255 minus bits 1 & 2 (SH-32 disabled)
	}
end

local p1 = { _comps = { character = true }, _owned = true, _settings = { health_info = { health = 100 } } }
local p_heavy = { _comps = { character = true }, _owned = true, _settings = { health_info = { health = 100 } } }
local p_remote = { _comps = { character = true }, _owned = false, _settings = { health_info = { health = 100 } } }

local m_hs_1 = make_health_state(100, 0, 35)
local s_hs_1 = make_health_state(100, 0, 35)
local m_hs_h = make_health_state(100, 15, 100)
local s_hs_h = make_health_state(100, 15, 100)
local s_hs_r = make_health_state(100, 0, 35)

local function make_game_state(gl_id)
	return {
		is_server = true,
		generated_level = { id = gl_id },
		players = {
			{ player_go = { exists = function() return true end, get = function() return p1 end } },
			{ player_go = { exists = function() return true end, get = function() return p_heavy end } },
			{ player_go = { exists = function() return true end, get = function() return p_remote end } },
		},
		entity_manager = {
			components = { health = {} },
			component_name_to_contexts = {
				health = {
					master = {
						[p1] = { state = m_hs_1 },
						[p_heavy] = { state = m_hs_h },
					},
					slave = {
						[p1] = { state = s_hs_1 },
						[p_heavy] = { state = s_hs_h },
						[p_remote] = { state = s_hs_r },
					},
				},
			},
			get_slave_entities = function() return {} end,
		},
	}
end

cur_state_name = "game"
cur_state = make_game_state("lvl_k01")

-- ============================================================================
-- 测试 2：K01 固定锁血（基准 100 -> 1 / 99 / 250；与 VIP 3 倍叠成 3；切回倍率放回；play_blocked 放回）
-- ============================================================================
CustomModifiersMod.apply_mods("k01_hp_mode=fixed;k01_hp_fixed=1")
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 1 and m_hs_1.hitpoints == 1, "fixed hp=1 sets max_hitpoints=1 and hitpoints=1")
-- 1 血挨 1 点伤害：hitpoints(1) - 1 = 0 <= 0（进入倒地），但 > constitution(-100) 不算致死直接死
s_hs_1.hitpoints = 1
s_hs_1.armor_min = 0; s_hs_1.armor_max = 0
local d1, _, lethal1 = HealthComponent:command_master(p1, {}, "do_damage", { power = 1, angle_incidence = 0, angle_hit = 0 })
check(approx(d1, 1) and (s_hs_1.hitpoints - d1 <= 0) and lethal1 == false,
	"1 HP taking 1 dmg drops to <=0 (downed) and not instant lethal (constitution=-100)")
s_hs_1.armor_min = 0; s_hs_1.armor_max = 35

-- 99 点血验证 1e-4 容差（不被旧 0.02 阈值吞掉）
CustomModifiersMod.apply_mods("k01_hp_mode=fixed;k01_hp_fixed=99")
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 99, "fixed hp=99 works accurately (not swallowed by 0.02 tolerance)")

-- 250 点血
CustomModifiersMod.apply_mods("k01_hp_mode=fixed;k01_hp_fixed=250")
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 250 and m_hs_1.hitpoints == 250, "fixed hp=250 sets max_hitpoints=250")

-- 固定锁血 1 + VIP 3 倍 -> 3 点血
CustomModifiersMod.vip_unit = p1
CustomModifiersMod.apply_mods("k01_hp_mode=fixed;k01_hp_fixed=1;vip_mode=1;vip_hp_mult=3")
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 3 and m_hs_h.max_hitpoints == 1,
	"fixed hp=1 stacked with VIP 3x -> VIP gets 3 HP, guard gets 1 HP: got " .. tostring(m_hs_1.max_hitpoints) .. "/" .. tostring(m_hs_h.max_hitpoints))
CustomModifiersMod.vip_unit = nil

-- 切回倍率模式（默认 1.0）-> 放回 100
CustomModifiersMod.apply_mods("k01_hp_mode=mult;k01_hp_mult=1")
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 100 and m_hs_1.hitpoints == 100 and m_hs_h.max_hitpoints == 100,
	"switching fixed -> mult 1.0 restores max_hitpoints=100")

-- play_blocked 时自动放回 100
CustomModifiersMod.apply_mods("k01_hp_mode=fixed;k01_hp_fixed=1")
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 1, "fixed hp=1 before play_blocked")
PLAY_BLOCKED = true
B.scan_hp(cur_state)
check(m_hs_1.max_hitpoints == 100, "play_blocked restores fixed hp back to 100")
PLAY_BLOCKED = false
CustomModifiersMod.apply_mods("reset")
B.scan_hp(cur_state)

-- ============================================================================
-- 测试 3：K01 护甲配置（各档写入、重甲天赋 15/100 关掉放回 15/100、外部改写换原值、play_blocked 放回）
-- ============================================================================
-- none (0/0)
CustomModifiersMod.apply_mods("k01_armor=none")
WorldManager:update(0.016)
check(m_hs_1.armor_min == 0 and m_hs_1.armor_max == 0 and s_hs_1.armor_min == 0 and s_hs_1.armor_max == 0,
	"k01_armor=none sets 0/0 on master & slave")
check(m_hs_h.armor_min == 0 and m_hs_h.armor_max == 0 and s_hs_h.armor_min == 0 and s_hs_h.armor_max == 0,
	"k01_armor=none overrides heavy-perk player to 0/0")
check(s_hs_r.armor_min == 0 and s_hs_r.armor_max == 0, "k01_armor=none updates remote slave armor to 0/0")

-- light (5/60) & heavy (15/100)
CustomModifiersMod.apply_mods("k01_armor=light")
WorldManager:update(0.016)
check(m_hs_1.armor_min == 5 and m_hs_1.armor_max == 60 and s_hs_1.armor_min == 5 and s_hs_1.armor_max == 60,
	"k01_armor=light sets 5/60")
CustomModifiersMod.apply_mods("k01_armor=heavy")
WorldManager:update(0.016)
check(m_hs_1.armor_min == 15 and m_hs_1.armor_max == 100 and s_hs_1.armor_min == 15 and s_hs_1.armor_max == 100,
	"k01_armor=heavy sets 15/100")

-- 关掉（回 vanilla）：普通潜兵回 0/35，重甲天赋潜兵回 15/100！
CustomModifiersMod.apply_mods("k01_armor=vanilla")
WorldManager:update(0.016)
check(m_hs_1.armor_min == 0 and m_hs_1.armor_max == 35 and s_hs_1.armor_min == 0 and s_hs_1.armor_max == 35,
	"vanilla restores normal player to 0/35")
check(m_hs_h.armor_min == 15 and m_hs_h.armor_max == 100 and s_hs_h.armor_min == 15 and s_hs_h.armor_max == 100,
	"vanilla restores heavy-perk player to 15/100 (not 0/35)")
check(s_hs_r.armor_min == 0 and s_hs_r.armor_max == 35, "vanilla restores remote slave to 0/35")

-- 外部改写换原值：切到 light(5/60) 后，外部把 p1 改成 8/40 -> 下一秒扫描认作新原值并重新写 5/60，关掉后回 8/40
CustomModifiersMod.apply_mods("k01_armor=light")
WorldManager:update(0.016)
m_hs_1.armor_min, m_hs_1.armor_max = 8, 40
s_hs_1.armor_min, s_hs_1.armor_max = 8, 40
WorldManager:update(1.0)
check(m_hs_1.armor_min == 5 and m_hs_1.armor_max == 60 and m_hs_1._hb_ctl_armor_orig.min == 8 and m_hs_1._hb_ctl_armor_orig.max == 40,
	"external armor rewrite updates orig to 8/40 and reapplies 5/60")
-- play_blocked 放回 8/40
PLAY_BLOCKED = true
WorldManager:update(0.016)
check(m_hs_1.armor_min == 8 and m_hs_1.armor_max == 40 and s_hs_1.armor_min == 8 and s_hs_1.armor_max == 40,
	"play_blocked restores armor to updated orig 8/40")
PLAY_BLOCKED = false
-- 还原 p1 为 0/35 供后续测试
CustomModifiersMod.apply_mods("reset")
WorldManager:update(0.016)
m_hs_1.armor_min, m_hs_1.armor_max = 0, 35
s_hs_1.armor_min, s_hs_1.armor_max = 0, 35

-- ============================================================================
-- 测试 4：K01 龟壳护背（区号 >=3、不碰 SH-32 1/2 号、正面 0/0 背后 15/100、改夹角原地改、关掉只删自己）
-- ============================================================================
local sh1_ref = s_hs_1.damage_zones[1]
local sh2_ref = s_hs_1.damage_zones[2]
CustomModifiersMod.apply_mods("k01_armor=shell;k01_shell_angle=150")
WorldManager:update(0.016)
check(#m_hs_1.damage_zones == 3 and #s_hs_1.damage_zones == 3, "shell adds zone #3 on both master and slave")
check(m_hs_1._hb_ctl_shell_idx == 3 and s_hs_1._hb_ctl_shell_idx == 3, "shell index recorded as 3 (>=3)")
check(s_hs_1.damage_zones[1] == sh1_ref and s_hs_1.damage_zones[2] == sh2_ref, "SH-32 zones 1 & 2 untouched")
check(s_hs_1.damage_zones[3].event == "hit_no_damage_zone", "shell zone sets safe vanilla flow event")
check(BitAux.is_bit_set(m_hs_1.enabled_damage_zones, 3) and BitAux.is_bit_set(s_hs_1.enabled_damage_zones, 3),
	"shell enables bit 3 on master and synced to slave")
check(not BitAux.is_bit_set(m_hs_1.enabled_damage_zones, 1) and not BitAux.is_bit_set(m_hs_1.enabled_damage_zones, 2),
	"SH-32 bits 1 & 2 remain disabled")

-- 正面 (0°) power=10 吃 0/0 护甲 -> 10 伤；背后 (180° = pi, 以及 -143° = -2.5) 吃 15/100 重甲 -> 0 伤（且 hit_zone=3）
local d_front, z_front = HealthComponent.calculate_damage(p1, 10, false, false, 0, 0, 1, false)
local d_back, z_back = HealthComponent.calculate_damage(p1, 10, false, false, 0, math.pi, 1, false)
local d_back2, z_back2 = HealthComponent.calculate_damage(p1, 10, false, false, 0, -2.5, 1, false)
local d_side_150, z_side_150 = HealthComponent.calculate_damage(p1, 10, false, false, 0, math.rad(90), 1, false)
check(approx(d_front, 10) and z_front == 0, "shell front hit (0 deg) takes full 10 dmg (0/0 armor)")
check(approx(d_back, 0) and z_back == 3 and approx(d_back2, 0) and z_back2 == 3,
	"shell back hit (180 / -143 deg) blocked by zone #3 (15/100 armor)")
check(approx(d_side_150, 10) and z_side_150 == 0, "shell 150 deg leaves 90 deg side exposed")

-- 改夹角 150 -> 240：原地修改 zone 3（不新增 4 号区），现在 90° 侧身也被背后重甲覆盖！
local z3_ref = s_hs_1.damage_zones[3]
CustomModifiersMod.apply_mods("k01_armor=shell;k01_shell_angle=240")
WorldManager:update(0.016)
check(#s_hs_1.damage_zones == 3 and s_hs_1.damage_zones[3] == z3_ref, "changing shell angle updates zone #3 in place")
local d_side_240, z_side_240 = HealthComponent.calculate_damage(p1, 10, false, false, 0, math.rad(90), 1, false)
check(approx(d_side_240, 0) and z_side_240 == 3, "shell 240 deg covers 90 deg side")

-- 模拟装备并卸下 SH-32（开/关 1 号位）不影响 3 号区，且远端从端同样加上 3 号区
check(#s_hs_r.damage_zones == 3 and s_hs_r._hb_ctl_shell_idx == 3, "remote slave also gets shell zone #3")
EntityAux.queue_command_master(p1, "health", "enable_damage_zone", 1)
EntityAux.queue_command_master(p1, "health", "disable_damage_zone", 1)
check(BitAux.is_bit_set(m_hs_1.enabled_damage_zones, 3) and #m_hs_1.damage_zones == 3,
	"equipping/unequipping SH-32 does not disturb shell zone #3")

-- 超过 8 个伤害区上限时不硬塞第 9 个区（不触发原版 assert<=8）
do
	local fake_hs = make_health_state(100, 0, 35)
	while #fake_hs.damage_zones < 8 do
		fake_hs.damage_zones[#fake_hs.damage_zones + 1] = { min = 0, max = 0.1, event = "hit_no_damage_zone", disabled = true }
	end
	C._sync_shell_zone(p1, fake_hs, true, true, 150)
	check(#fake_hs.damage_zones == 8 and fake_hs._hb_ctl_shell_idx == nil,
		"shell refuses to append 9th zone when damage_zones already at cap 8")
end

-- 离开 shell 档：关掉 3 号位并只删除自己加的 3 号区，1/2 号区原样不动，护甲放回原值
CustomModifiersMod.apply_mods("k01_armor=vanilla")
WorldManager:update(0.016)
check(#m_hs_1.damage_zones == 2 and #s_hs_1.damage_zones == 2 and #s_hs_r.damage_zones == 2, "leaving shell removes only zone #3 on master, local slave & remote slave")
check(s_hs_1.damage_zones[1] == sh1_ref and s_hs_1.damage_zones[2] == sh2_ref, "SH-32 zones 1 & 2 intact after leaving shell")
check(not BitAux.is_bit_set(m_hs_1.enabled_damage_zones, 3), "leaving shell disables bit 3 on master")
check(m_hs_1.armor_min == 0 and m_hs_1.armor_max == 35 and m_hs_h.armor_min == 15 and m_hs_h.armor_max == 100,
	"leaving shell restores base armor on both normal and heavy-perk players")

-- HellBox 关掉（is_off）时护甲/龟壳自动放回
CustomModifiersMod.apply_mods("k01_armor=shell;k01_shell_angle=150")
WorldManager:update(0.016)
check(#m_hs_1.damage_zones == 3 and m_hs_1.armor_max == 0, "shell active before HellBoxAlive off")
HellBoxAlive._on = false
WorldManager:update(0.016)
check(#m_hs_1.damage_zones == 2 and m_hs_1.armor_max == 35 and m_hs_h.armor_max == 100,
	"HellBoxAlive off restores armor and removes shell zone")
HellBoxAlive._on = true
CustomModifiersMod.apply_mods("reset")
WorldManager:update(0.016)

-- ============================================================================
-- 测试 5：K01 转向灵活度（update_masters 总包装延迟补装、r^k 映射、不碰 crawl、抛错还原、类表替换重装）
-- ============================================================================
local seen_turn = {}
local throw_um = false
local function make_cc_cls()
	return {
		update_masters = function(self, entities, dt)
			seen_turn = {}
			for u, ctx in pairs(entities) do
				local ci = ctx.settings.character_info
				seen_turn[u] = {
					rot = ci.rotation_speed,
					sprint = ci.rotation_speed_sprint,
					carry = ci.rotation_speed_carry,
					crawl = ci.rotation_speed_crawl,
				}
			end
			if throw_um then error("cc_um_boom") end
			return "um_done"
		end,
	}
end
CharacterComponent = make_cc_cls()
local logs_before_cc = #CTL_LOGS
WorldManager:update(1.0)
check(CharacterComponent._hb_ctl_cc == true, "CharacterComponent.update_masters hooked lazily on tick")
check(#CTL_LOGS > logs_before_cc, "install log written on first CharacterComponent hook")
local logs_after_cc = #CTL_LOGS
WorldManager:update(0.016)
check(#CTL_LOGS == logs_after_cc, "idempotent tick does not duplicate CharacterComponent install log")

local ci_male = { rotation_speed = 0.0005, rotation_speed_sprint = 0.05, rotation_speed_carry = 0.0005, rotation_speed_crawl = 0.2 }
local ci_female = { rotation_speed = 0.0005, rotation_speed_sprint = 0.05, rotation_speed_carry = 0.0005, rotation_speed_crawl = 0.2 }
local entities_cc = {
	[p1] = { settings = { character_info = ci_male } },
	[p_heavy] = { settings = { character_info = ci_female } },
}

-- k01_turn = 1.0（原版）：不改写也不进栈
CustomModifiersMod.apply_mods("k01_turn=1.0")
CharacterComponent:update_masters(entities_cc, 0.016)
check(approx(seen_turn[p1].rot, 0.0005) and next(C._orig_stack) == nil, "k01_turn=1.0 leaves rotation_speed untouched")

-- k01_turn = 0.35：看到 r ^ 0.35，crawl 不变，调用完恢复原值
CustomModifiersMod.apply_mods("k01_turn=0.35")
local um_ret = CharacterComponent:update_masters(entities_cc, 0.016)
check(um_ret == "um_done", "update_masters forwards return value")
check(
	approx(seen_turn[p1].rot, math.pow(0.0005, 0.35))
	and approx(seen_turn[p1].sprint, math.pow(0.05, 0.35))
	and approx(seen_turn[p1].carry, math.pow(0.0005, 0.35))
	and approx(seen_turn[p1].crawl, 0.2),
	"k01_turn=0.35 applies r^0.35 to rot/sprint/carry and leaves crawl=0.2 untouched"
)
check(approx(seen_turn[p_heavy].rot, math.pow(0.0005, 0.35)), "multiple distinct character_info tables all overridden")
check(
	approx(ci_male.rotation_speed, 0.0005)
	and approx(ci_male.rotation_speed_sprint, 0.05)
	and approx(ci_male.rotation_speed_carry, 0.0005)
	and approx(ci_female.rotation_speed, 0.0005),
	"character_info tables fully restored after update_masters"
)

-- update_masters 抛错也必须恢复原值
throw_um = true
local ok_um = pcall(CharacterComponent.update_masters, CharacterComponent, entities_cc, 0.016)
throw_um = false
check(not ok_um and approx(ci_male.rotation_speed, 0.0005) and approx(ci_female.rotation_speed_sprint, 0.05) and next(C._orig_stack) == nil,
	"character_info restored even when update_masters throws")

-- play_blocked 时不改转向
PLAY_BLOCKED = true
CharacterComponent:update_masters(entities_cc, 0.016)
check(approx(seen_turn[p1].rot, 0.0005), "play_blocked disables k01_turn override")
PLAY_BLOCKED = false

-- 类表被替换后下一帧自动重装
CharacterComponent = make_cc_cls()
check(CharacterComponent._hb_ctl_cc == nil, "fresh CharacterComponent has no mark")
WorldManager:update(1.0)
check(CharacterComponent._hb_ctl_cc == true, "CharacterComponent hook reinstalled after class table replacement")
CharacterComponent:update_masters(entities_cc, 0.016)
check(approx(seen_turn[p1].rot, math.pow(0.0005, 0.35)), "reinstalled hook applies k01_turn=0.35")

-- ============================================================================
-- 测试 6：老字段 156 dive_dist_mult 独立生效（不再依赖 dive_bowling_on，默认 1.0）
-- ============================================================================
CustomModifiersMod.install_hooks()
CustomModifiersMod.apply_mods("dive_bowling_on=0;dive_dist_mult=2")
local dodge_ctx = { state = {} }
CharacterStateDodge.on_enter(p1, dodge_ctx)
check(approx(dodge_ctx.state.wanted_move_speed, 20), "dive_dist_mult=2 scales dodge speed without dive_bowling_on")

CustomModifiersMod.apply_mods("dive_bowling_on=1")
local dodge_ctx2 = { state = {} }
CharacterStateDodge.on_enter(p1, dodge_ctx2)
check(approx(dodge_ctx2.state.wanted_move_speed, 10), "dive_dist_mult defaults to 1.0 even when dive_bowling_on=1")

-- ============================================================================
-- 测试 7：换局与退出清理
-- ============================================================================
cur_state = make_game_state("lvl_next")
WorldManager:update(0.016)
check(C._scan_acc == 0 or C._scan_acc < 0.05, "reset on level change resets scan accumulator")
StateGame:on_exit()
check(C._last_k01_armor == nil and C._last_k01_shell_angle == nil and next(C._orig_stack) == nil,
	"StateGame.on_exit invokes C.reset cleanly")

-- ============================================================================
-- 测试 8～17：批次 2 部分 B — K02（E007～E010）与 K03（E011～E016）游戏侧全量离线校验
-- ============================================================================
do
	-- 构造覆盖 K02/K03 全部组件的真实模拟环境（延迟定义类表以同时验证幂等补装与类表替换重装）
	local B_CMD_LOG = {}
	local function find_last_cmd(u, comp, cmd)
		for i = #B_CMD_LOG, 1, -1 do
			local e = B_CMD_LOG[i]
			if e.u == u and e.comp == comp and e.cmd == cmd then return e end
		end
		return nil
	end
	local function count_cmd(u, comp, cmd)
		local n = 0
		for i = 1, #B_CMD_LOG do
			local e = B_CMD_LOG[i]
			if e.u == u and e.comp == comp and e.cmd == cmd then n = n + 1 end
		end
		return n
	end

	-- 扩展状态机、技能、状态模板与物理世界桩
	CharacterStateIdle = { name = "CharacterStateIdle" }
	CharacterStateWalk = { name = "CharacterStateWalk" }
	CharacterStateSprint = { name = "CharacterStateSprint" }
	CharacterStateFire = { name = "CharacterStateFire" }
	CharacterStateMelee = { name = "CharacterStateMelee" }
	CharacterStateStratagems = { name = "CharacterStateStratagems" }
	CharacterStateSeated = { name = "CharacterStateSeated" }
	CharacterStateCarry = { name = "CharacterStateCarry" }
	CharacterStateExtract = { name = "CharacterStateExtract" }
	CharacterStateInteract = { name = "CharacterStateInteract" }
	CharacterStateJump = { name = "CharacterStateJump" }
	CharacterStateKnockedDown = { name = "CharacterStateKnockedDown" }
	CharacterStateDead = { name = "CharacterStateDead" }
	CharacterStateDownedIdle = { name = "CharacterStateDownedIdle" }
	CharacterStateDodge.name = "CharacterStateDodge"

	CharacterSubstateIdle = { name = "CharacterSubstateIdle" }
	CharacterSubstateJog = { name = "CharacterSubstateJog" }
	CharacterSubstateSprint = { name = "CharacterSubstateSprint" }

	CharacterStateMachine = {
		change_state = function(u, ctx, next_state)
			assert(next_state ~= nil, "nil next_state")
			assert(ctx.state.new_state == nil, "Setting multiple states in one frame")
			if next_state == ctx.state.current_state then return end
			ctx.state.new_state = next_state
		end,
	}
	CharacterSubstateMachine = {
		change_state = function(u, ctx, next_sub)
			assert(next_sub ~= nil, "nil next_sub")
			assert(ctx.state.new_substate == nil, "Setting multiple substates in one frame")
			if next_sub == ctx.state.current_substate then return end
			ctx.state.new_substate = next_sub
		end,
	}

	Vector3Aux = {
		unbox = function(t) return { x = t.x or 0, y = t.y or 0, z = t.z or 0 } end,
		box = function(dst, v) dst.x, dst.y, dst.z = v.x or 0, v.y or 0, v.z or 0; return dst end,
	}

	LoadoutSettings = {
		perks = {
			[1] = { name = "perk_adrenaline" },
			[2] = { name = "perk_teleport_shield" },
			[3] = { name = "perk_heavy_armor" },
		},
		get_upgraded_settings = function(u, upg)
			return u and u._settings or nil
		end,
	}

	StatusTemplateSettings.regular_burn = {
		power = 24,
		duration = 5,
		element = "fire",
		status_name = "burn",
	}

	StatusLookup = { slow = 1, stun = 2, confuse = 3, burn = 4, damage = 5, knockdown = 6 }
	StatusElementLookup = { lightning = 1, poison = 2, fire = 3, psychic = 4, environment = 5, generic_stun = 6, knockdown = 7, physical = 8 }

	local THROW_BURN_UPD = false
	StatusSettings = {
		burn = {
			activate_master = function(u, sc, inst, st, tpl)
				inst.health_state = EntityAux.state(u, "health")
				inst.timer = tpl.duration
				inst.power = tpl.power
				inst.active = true
				inst.damage_timer = 0.25
			end,
			update_master = function(u, sc, st, eff, dt)
				if eff.remove then return end
				if THROW_BURN_UPD then error("burn_upd_boom") end
				eff.timer = eff.timer - dt
				if eff.timer <= 0 then
					StatusSettings.burn.deactivate_master(u, sc, st, eff)
				elseif eff.health_state and eff.health_state.is_dodging then
					StatusSettings.burn.deactivate_master(u, sc, st, eff)
				end
			end,
			deactivate_master = function(u, sc, st, eff)
				eff.remove = true
				eff.active = false
			end,
		},
	}

	ExplosionManager = {
		do_explosion = function(self, instigator, pos_box, info) end,
	}

	local THROW_TS_ODT = false
	TeleportShieldComponent = {
		on_damage_taken = function(self, u, ctx, dmg, data)
			local st = ctx.state
			if THROW_TS_ODT then error("ts_odt_boom") end
			if dmg > 0 then
				st.teleport_shield_activated = false
				st.cooldown_timer = ctx.settings.teleport_shield_info.cooldown
				st.should_teleport = true
				st.dirty = true
			end
		end,
	}

	PredictionUtility = {
		is_shield_authoritative = function() return true end,
	}

	local function make_shield_comp()
		return {
			calculate_damage = function(u, power, armorignore, armorpiercing, angle_inc, angle_hit, dt)
				local ss = EntityAux.state(u, "shield")
				if (power or 0) <= 0 then return 0, false end
				local armor = 0
				if not armorignore and type(ss) == "table" then
					local t = math.clamp((angle_inc or 0) * 2 / math.pi, 0, 1)
					armor = math.lerp(ss.armor_min or 0, ss.armor_max or 0, t)
					if armorpiercing then armor = armor * 0.5 end
				end
				local dmg = math.max((power - armor) * (dt or 1), 0)
				local broke = type(ss) == "table" and ((ss.shieldpoints or 0) - dmg <= 0) or false
				return dmg, broke
			end,
			on_damage_taken = function(self, u, ctx, dmg, data)
				if dmg > 0 then
					ctx.state.shieldpoints = math.max((ctx.state.shieldpoints or 0) - dmg, 0)
					ctx.state.dirty = true
				end
			end,
			command_master = function(self, u, ctx, cmd, data)
				local st = ctx.state
				if cmd == "do_damage" then
					if st.shield_activated and (st.shieldpoints or 0) > 0 and not data.ignore_shields then
						local dmg = ShieldComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time)
						self:on_damage_taken(u, ctx, dmg, data)
						data.power = 0
						data.hit_status_effects = nil
					end
					st.shield_regen_timer = st.shield_regen_delay
				end
			end,
			filter_slave_command = function(self, u, ctx, cmd, data)
				local st = ctx.state
				if cmd == "do_damage" then
					local dmg = ShieldComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time)
					if PredictionUtility.is_shield_authoritative(u) and (st.shieldpoints or 0) > 0 then
						st.shieldpoints = st.predicted_shieldpoints
						self:on_damage_taken(u, ctx, dmg, data)
						st.predicted_shieldpoints = st.shieldpoints
						st.predicted_shieldpoints_timer = 2
						data.power = 0
						data.hit_status_effects = nil
					end
				end
			end,
		}
	end
	ShieldComponent = make_shield_comp()

	-- 用完整版 HealthComponent 替换（模拟类表替换重装，支持真实扣血与 do_heal）
	HealthComponent = {
		get_damage_zone = HealthComponent.get_damage_zone,
		calculate_damage = function(u, power, armorignore, armorpiercing, angle_incidence, angle_hit, delta_time, ignore_armor)
			local hs = EntityAux.state(u, "health")
			if (power or 0) <= 0 then return 0, 0, false end
			local t = math.clamp((angle_incidence or 0) * 2 / math.pi, 0, 1)
			local armor = 0
			if not armorignore and not ignore_armor and type(hs) == "table" then
				armor = math.lerp(hs.armor_min or 0, hs.armor_max or 0, t)
				if armorpiercing then armor = math.max(0, armor - 15) end
			end
			local dmg = math.max((power - armor) * (delta_time or 1), 0)
			local lethal = type(hs) == "table" and ((hs.hitpoints or 0) - dmg <= (hs.constitution or -100)) or false
			return dmg, 0, lethal
		end,
		command_master = function(self, u, ctx, cmd, data)
			local st = ctx.state
			if cmd == "do_damage" then
				local dmg = HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
				if dmg > 0 then
					st.hitpoints_real = st.hitpoints_real - dmg
					st.hitpoints = math.ceil(st.hitpoints_real)
					local s_hs = EntityAux.state(u, "health")
					if s_hs and s_hs ~= st then
						s_hs.hitpoints = st.hitpoints
						s_hs.is_downed = st.hitpoints <= 0 and st.hitpoints > st.constitution
						s_hs.is_dead = st.hitpoints <= st.constitution
					end
				end
				return dmg
			elseif cmd == "request_do_damage" then
				local dmg = tonumber(data.damage_hitpoints) or 0
				if dmg > 0 then
					st.hitpoints_real = st.hitpoints_real - dmg
					st.hitpoints = math.ceil(st.hitpoints_real)
				end
				return dmg
			elseif cmd == "do_heal" then
				if st.hitpoints_real > st.constitution then
					st.hitpoints_real = st.hitpoints_real + data
					st.hitpoints = math.ceil(math.min(st.hitpoints_real, st.max_hitpoints))
				end
			end
		end,
		filter_slave_command = function(self, u, ctx, cmd, data)
			if cmd == "do_damage" then
				return HealthComponent.calculate_damage(u, data.power, data.armorignore, data.armorpiercing, data.angle_incidence or 0, data.angle_hit or 0, data.delta_time, data.ignore_armor)
			end
		end,
		command_slave = function(self, u, ctx, cmd, data) end,
	}

	-- 构造本部分测试专用对局（含本地潜兵 bp1、带肾上腺素+位移天赋的 bp2、SH-20 背包、带盾光能敌军 benemy）
	local bp1 = { _comps = { character = true, health = true, shield = true, status = true, teleport_shield = true, inventory = true }, _owned = true, x = 10, y = 10 }
	local bp2 = { _comps = { character = true, health = true, shield = true, status = true, teleport_shield = true, inventory = true }, _owned = true, x = 20, y = 10 }
	local benemy = { _comps = { enemy = true, health = true, shield = true, status = true }, _owned = true, x = 15, y = 10 }
	local sh20_mk3 = {
		_alive = true,
		_comps = { upgradeable = true, shield_pack = true },
		_states = { upgradeable = { upgrade_value = 2 } },
		_settings = {
			backpack_info = {
				character_shield_info = {
					shield = 100,
					shield_regen = 40,
					shield_regen_delay = 10,
					armor_min = 0,
					armor_max = 0,
				},
			},
		},
	}

	local function make_full_hs(hp, decay)
		return {
			hitpoints = hp,
			hitpoints_real = hp,
			max_hitpoints = hp,
			hitpoints_decay = decay,
			constitution = -100,
			constitution_decay = 2,
			health_info = { health = hp, health_decay = decay, armor_min = 0, armor_max = 0 },
			armor_min = 0,
			armor_max = 0,
			is_downed = false,
			is_dead = false,
			is_dodging = false,
			damage_zones = make_sh32_zones(),
			enabled_damage_zones = 252,
		}
	end

	local function make_full_ss(cap, regen, delay, active)
		return {
			max_shieldpoints = cap,
			shieldpoints = cap,
			shieldpoints_remainder = 0,
			shield_regen = regen,
			shield_regen_delay = delay,
			shield_regen_timer = 0,
			shield_activated = active,
			armor_min = 0,
			armor_max = 0,
			predicted_shieldpoints = cap,
			shield_info = { shield = 0, shield_regen = 0, shield_regen_delay = math.huge, armor_min = 0, armor_max = 0 },
		}
	end

	local function make_cs(ms, inv)
		return {
			current_state = CharacterStateIdle,
			current_substate = CharacterSubstateIdle,
			collision_enabled = true,
			has_spawned = true,
			is_seated = false,
			current_seat_unit = nil,
			current_carry_unit = nil,
			has_extracted = false,
			enter_vehicle_interpolation = false,
			interactor_state = { busy = false },
			mover_state = ms,
			inventory_state = inv,
			input = { movement = { x = 0, y = 0, z = 0 }, aim = { x = 0, y = 0, z = 0 } },
			sprint_state = nil,
		}
	end

	local b_hs1, b_shs1 = make_full_hs(100, -2), make_full_hs(100, -2)
	local b_hs2, b_shs2 = make_full_hs(100, -12), make_full_hs(100, -12)
	local b_hse, b_shse = make_full_hs(500, 0), make_full_hs(500, 0)
	local b_ss1 = make_full_ss(0, 0, math.huge, false)
	local b_ss2 = make_full_ss(100, 40, 10, true)
	local b_sse = make_full_ss(100, 20, 5, true)
	local b_ms1 = { velocity = { x = 0, y = 0, z = 0 }, move_speed = 0 }
	local b_ms2 = { velocity = { x = 0, y = 0, z = 0 }, move_speed = 0 }
	local b_inv1 = { perk = 0, backpack = nil }
	local b_inv2 = { perk = 2, backpack = sh20_mk3 } -- perk_teleport_shield + SH-20 Mk3
	local b_cs1 = make_cs(b_ms1, b_inv1)
	local b_cs2 = make_cs(b_ms2, b_inv2)
	local b_ts1 = { enable_teleport_shield = false, teleport_shield_activated = false, should_teleport = false, cooldown_timer = 35 }
	local b_ts2 = { enable_teleport_shield = true, teleport_shield_activated = true, should_teleport = false, cooldown_timer = 0 }

	-- 射线与 mover_fits_at 模拟
	local RAY_HIT = true
	local RAY_Z = 0.0
	local RAY_HAS_SURF = true
	local MOVER_FITS = true
	local HAS_MOVER = true
	local ground_unit = { _alive = true, _has_sp = true }
	local ground_actor = { _u = ground_unit }
	Actor = { unit = function(a) return a and a._u or nil end }
	Unit.has_data = function(u, k) return u == ground_unit and k == "surface_properties" and RAY_HAS_SURF end
	Unit.mover_fits_at = function(u, idx, pos) return MOVER_FITS end
	Unit.mover = function(u) return HAS_MOVER and {} or nil end
	PhysicsWorld = {
		immediate_raycast = function(pw, from, dir, len, mode, _, filter)
			if not RAY_HIT then return false end
			return true, { x = from.x, y = from.y, z = RAY_Z }, 10, { x = 0, y = 0, z = 1 }, ground_actor
		end,
	}

	local b_state = {
		is_server = true,
		generated_level = { id = "lvl_part_b" },
		physics_world = {},
		players = {
			{ player_go = { exists = function() return true end, get = function() return bp1 end } },
			{ player_go = { exists = function() return true end, get = function() return bp2 end } },
		},
		entity_manager = {
			components = { health = HealthComponent, shield = ShieldComponent },
			component_name_to_contexts = {
				health = {
					master = { [bp1] = { state = b_hs1 }, [bp2] = { state = b_hs2 }, [benemy] = { state = b_hse } },
					slave = { [bp1] = { state = b_shs1 }, [bp2] = { state = b_shs2 }, [benemy] = { state = b_shse } },
				},
				shield = {
					master = { [bp1] = { state = b_ss1 }, [bp2] = { state = b_ss2 }, [benemy] = { state = b_sse } },
					slave = { [bp1] = { state = b_ss1 }, [bp2] = { state = b_ss2 }, [benemy] = { state = b_sse } },
				},
				character = {
					master = { [bp1] = { state = b_cs1 }, [bp2] = { state = b_cs2 } },
					slave = { [bp1] = { state = b_cs1 }, [bp2] = { state = b_cs2 } },
				},
				mover = {
					master = { [bp1] = { state = b_ms1 }, [bp2] = { state = b_ms2 } },
					slave = { [bp1] = { state = b_ms1 }, [bp2] = { state = b_ms2 } },
				},
				inventory = {
					master = { [bp1] = { state = b_inv1 }, [bp2] = { state = b_inv2 } },
					slave = { [bp1] = { state = b_inv1 }, [bp2] = { state = b_inv2 } },
				},
				teleport_shield = {
					master = { [bp1] = { state = b_ts1 }, [bp2] = { state = b_ts2 } },
					slave = { [bp1] = { state = b_ts1 }, [bp2] = { state = b_ts2 } },
				},
			},
			get_slave_entities = function(self, comp)
				local g = self.component_name_to_contexts[comp]
				return g and g.slave or {}
			end,
		},
	}

	-- 扩展 EntityAux 支持本部分全部组件的命令执行与状态查询
	EntityAux.state = function(u, c)
		local g = b_state.entity_manager.component_name_to_contexts[c]
		if g and g.slave and g.slave[u] then return g.slave[u].state end
		return type(u) == "table" and u._states and u._states[c] or nil
	end
	EntityAux.state_master = function(u, c)
		local g = b_state.entity_manager.component_name_to_contexts[c]
		if g and g.master and g.master[u] then return g.master[u].state end
		return type(u) == "table" and u._mstates and u._mstates[c] or nil
	end
	EntityAux.queue_command_master = function(u, comp, cmd, arg)
		B_CMD_LOG[#B_CMD_LOG + 1] = { u = u, comp = comp, cmd = cmd, arg = arg }
		if comp == "health" then
			local hs = EntityAux.state_master(u, "health")
			if hs and cmd == "set_health_decay" then
				hs.hitpoints_decay = arg or (hs.health_info and hs.health_info.health_decay) or 0
			end
		elseif comp == "shield" then
			local ss = EntityAux.state_master(u, "shield")
			if ss then
				if cmd == "set_shieldpoints" then
					ss.shieldpoints = math.max(arg, 0)
					ss.dirty = true
				elseif cmd == "set_shield_activated" then
					ss.shield_activated = arg
					ss.dirty = true
				elseif cmd == "set_shield_info" then
					ss.max_shieldpoints = arg.shield
					ss.armor_min = arg.armor_min or 0
					ss.armor_max = arg.armor_max or 0
					ss.shieldpoints = ss.shieldpoints or ss.max_shieldpoints -- 精确复现原版 0 or max 坑
					ss.shieldpoints_remainder = 0
					ss.shield_regen_timer = 0
					ss.shield_regen = arg.shield_regen
					ss.shield_regen_delay = arg.shield_regen_delay
					ss.dirty = true
				elseif cmd == "reset_shield_info" then
					ss.max_shieldpoints = ss.shield_info.shield
					ss.shieldpoints = ss.max_shieldpoints
					ss.shield_regen = ss.shield_info.shield_regen
					ss.shield_regen_delay = ss.shield_info.shield_regen_delay
					ss.dirty = true
				end
			end
		elseif comp == "teleport_shield" then
			local ts = EntityAux.state_master(u, "teleport_shield")
			if ts then
				if cmd == "enable" then
					ts.enable_teleport_shield = true
				elseif cmd == "disable" then
					ts.enable_teleport_shield = false
				elseif cmd == "temp_disable" and ts.enable_teleport_shield then
					ts.enable_teleport_shield = false
					ts.disabled_temp = true
				elseif cmd == "temp_enable" and ts.disabled_temp then
					ts.enable_teleport_shield = true
					ts.disabled_temp = nil
				end
			end
		elseif comp == "character" then
			local cs = EntityAux.state_master(u, "character")
			if cs and cmd == "do_knockdown" and not EntityAux.state(u, "health").is_downed then
				cs.do_knockdown = true
			end
		end
	end

	cur_state_name = "game"
	cur_state = b_state
	CustomModifiersMod.apply_mods("reset")

	-- 触发一次 tick：验证所有 K02/K03 新钩子全部幂等延迟补装成功
	WorldManager:update(0.016)
	check(HealthComponent._hb_ctl_hc_cm == true and HealthComponent._hb_bus_hc_cm == true,
		"HealthComponent reinstalled cleanly for both bus and controls")
	check(ShieldComponent._hb_bus_sc_cm == true and ShieldComponent._hb_ctl_sc_cm == true
		and ShieldComponent._hb_ctl_sc_fsc == true and ShieldComponent._hb_ctl_sc_odt == true,
		"ShieldComponent hooked by both bus and controls (cm/fsc/odt)")
	check(CharacterStateMachine._hb_ctl_csm == true and CharacterSubstateMachine._hb_ctl_cssm == true,
		"CharacterStateMachine & CharacterSubstateMachine hooked lazily")
	check(TeleportShieldComponent._hb_ctl_ts_odt == true and ExplosionManager._hb_ctl_exm == true
		and CharacterStateDodge._hb_ctl_dodge_enter == true
		and StatusSettings.burn._hb_ctl_burn_act == true and StatusSettings.burn._hb_ctl_burn_upd == true,
		"TeleportShield / ExplosionManager / Dodge / StatusSettings.burn all hooked lazily")

	-- ------------------------------------------------------------------------
	-- 测试 8：K02 E007 自然回血模式（归零 / 静止高速回血 / 天赋原值保护 / 倒地不碰 / play_blocked）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k02_regen_mode=none")
	WorldManager:update(0.016)
	check(approx(b_hs1.hitpoints_decay, 0) and approx(b_hs2.hitpoints_decay, 0),
		"E007 none sets hitpoints_decay=0 on normal and adrenaline players")

	-- 模拟 set_loadout 外部重设肾上腺素 -12 -> 识别为新原值并重新压回 0
	b_hs1.hitpoints_decay = -12
	WorldManager:update(0.016)
	check(approx(b_hs1.hitpoints_decay, 0) and approx(b_hs1._hb_ctl_decay_orig, -12),
		"E007 detects external perk_adrenaline (-12) rewrite and records new orig")
	-- 切回原版 -> 还原各自原值（-12 / -12）
	CustomModifiersMod.apply_mods("k02_regen_mode=vanilla")
	WorldManager:update(0.016)
	check(approx(b_hs1.hitpoints_decay, -12) and approx(b_hs2.hitpoints_decay, -12),
		"E007 vanilla restores adrenaline orig -12 on both players")
	b_hs1.hitpoints_decay = -2 -- 恢复普通潜兵默认 -2

	-- 静止高速回血（max_hp=200，rate=0.15 -> -30/s；delay=0.5s）
	b_hs1.max_hitpoints = 200
	CustomModifiersMod.apply_mods("k02_regen_mode=still;k02_still_rate=0.15;k02_still_delay=0.5")
	b_ms1.velocity = { x = 3, y = 0, z = 0 }
	WorldManager:update(0.6)
	check(approx(b_hs1.hitpoints_decay, 0), "E007 still moving keeps decay=0")
	b_ms1.velocity = { x = 0, y = 0, z = 0 }
	WorldManager:update(0.3)
	check(approx(b_hs1.hitpoints_decay, 0), "E007 still < 0.5s delay keeps decay=0")
	WorldManager:update(0.25)
	check(approx(b_hs1.hitpoints_decay, -30), "E007 still >= 0.5s sets -(0.15 * 200) = -30")
	-- 开火立即归零
	b_cs1.current_state = CharacterStateFire
	WorldManager:update(0.016)
	check(approx(b_hs1.hitpoints_decay, 0), "E007 firing immediately resets decay to 0")
	b_cs1.current_state = CharacterStateIdle
	-- 坐车立即归零
	WorldManager:update(0.6)
	check(approx(b_hs1.hitpoints_decay, -30), "E007 still resumes -30 after idle delay")
	b_cs1.is_seated = true
	WorldManager:update(0.016)
	check(approx(b_hs1.hitpoints_decay, 0), "E007 seated immediately resets decay to 0")
	b_cs1.is_seated = false
	-- 倒地期间绝不写 set_health_decay，constitution_decay 不受影响
	local decay_cmds_before_down = count_cmd(bp1, "health", "set_health_decay")
	b_hs1.hitpoints_real = -20; b_shs1.is_downed = true
	WorldManager:update(0.6)
	check(count_cmd(bp1, "health", "set_health_decay") == decay_cmds_before_down and b_hs1.constitution_decay == 2,
		"E007 does not touch health_decay or constitution_decay while downed")
	b_hs1.hitpoints_real = 100; b_shs1.is_downed = false; b_hs1.max_hitpoints = 100
	-- play_blocked 放回原值 -2 / -12
	PLAY_BLOCKED = true
	WorldManager:update(0.016)
	check(approx(b_hs1.hitpoints_decay, -2) and approx(b_hs2.hitpoints_decay, -12),
		"E007 play_blocked restores original hitpoints_decay (-2 / -12)")
	PLAY_BLOCKED = false
	CustomModifiersMod.apply_mods("reset")
	WorldManager:update(0.016)

	-- ------------------------------------------------------------------------
	-- 测试 9：K02 E008 天生能量护盾（0 or max 补满 / 血量缩放不重设延迟 / SH-20 合并与保护 / 上下车 / 关掉放回）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k02_shield_on=1;k02_shield_cap=0.5;k02_shield_delay=4;k02_shield_rate=60")
	WorldManager:update(0.016)
	check(b_ss1.shield_activated == true and b_ss1.max_shieldpoints == 50 and b_ss1.shieldpoints == 50
		and b_ss1.shield_regen == 60 and approx(b_ss1.shield_regen_delay, 4),
		"E008 activates innate shield and fills 50/50 (fixes Lua 0-or-max trap)")
	-- bp2 背着 SH-20 Mk3 (100/40/10)，与 E008 (50/60/4) 合并取优：100/60/4
	check(b_ss2.shield_activated == true and b_ss2.max_shieldpoints == 100 and b_ss2.shield_regen == 60
		and approx(b_ss2.shield_regen_delay, 4),
		"E008 merges with SH-20 Mk3 taking max cap(100), max regen(60), min delay(4)")
	-- 修改容量/血量时不重置 shield_regen_timer
	b_ss1.shield_regen_timer = 3.2
	b_hs1.max_hitpoints = 200
	WorldManager:update(0.016)
	check(b_ss1.max_shieldpoints == 100 and approx(b_ss1.shield_regen_timer, 3.2),
		"E008 scales cap with max_hitpoints without resetting shield_regen_timer")
	b_hs1.max_hitpoints = 100
	WorldManager:update(0.016)
	check(b_ss1.max_shieldpoints == 50 and b_ss1.shieldpoints <= 50, "E008 clamps shieldpoints when cap shrinks")
	-- 模拟丢掉 SH-20（原版会发 set_shield_activated=false）-> 下一帧自动重开 E008 盾（50）
	b_inv2.backpack = nil
	b_ss2.shield_activated = false
	WorldManager:update(0.016)
	check(b_ss2.shield_activated == true and b_ss2.max_shieldpoints == 50 and b_ss2.shieldpoints == 50,
		"E008 reactivates shield at 50 after dropping SH-20")
	-- 重新背上 SH-20 Mk3 后关闭 E008：bp1（无背包）关盾清零，bp2（背着 SH-20）保留开启并回到 100/40/10
	b_inv2.backpack = sh20_mk3
	WorldManager:update(0.016)
	check(b_ss2.max_shieldpoints == 100, "E008 re-merges SH-20 Mk3 on pickup")
	-- 上车暂停盾，下车恢复且不白嫖满盾
	b_ss1.shieldpoints = 20
	b_cs1.is_seated = true
	WorldManager:update(0.016)
	check(b_ss1.shield_activated == false, "E008 pauses shield while seated")
	b_cs1.is_seated = false
	WorldManager:update(0.016)
	check(b_ss1.shield_activated == true and b_ss1.shieldpoints == 20, "E008 resumes shield on seat exit without free refill")
	-- 关闭 E008
	CustomModifiersMod.apply_mods("k02_shield_on=0")
	WorldManager:update(0.016)
	check(b_ss1.shield_activated == false and b_ss1.max_shieldpoints == 0 and b_ss1.shieldpoints == 0,
		"E008 off deactivates and resets non-SH20 player shield")
	check(b_ss2.shield_activated == true and b_ss2.max_shieldpoints == 100 and b_ss2.shield_regen == 40
		and approx(b_ss2.shield_regen_delay, 10),
		"E008 off preserves SH-20 active and restores 100/40/10")
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 10：K02 E009 过量治疗转护盾（满血溢出 / 上限 / 手动衰减非负 / 与 E008/SH-20 共存）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k02_overheal_on=1;k02_overheal_ratio=0.5;k02_overheal_cap=0.5;k02_overheal_decay=0.05")
	WorldManager:update(0.016)
	-- 未满血（60 + 20 = 80 <= 100）不产生过量盾
	b_hs1.hitpoints_real = 60; b_hs1.hitpoints = 60
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_heal", 20)
	check(b_ss1.shield_activated == false and b_ss1.shieldpoints == 0, "E009 non-overflow heal does not create shield")
	-- 部分溢出（80 + 50 = 130 -> 溢出 30 * 0.5 = 15 盾）
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_heal", 50)
	check(b_ss1.shield_activated == true and b_ss1.shieldpoints == 15 and b_ss1.shield_regen == 0,
		"E009 partial overflow adds 15 temp shield with shield_regen=0 (never negative)")
	-- 满血大奶封顶 50% 最大血量 = 50
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_heal", 200)
	check(b_ss1.shieldpoints == 50 and b_ss1.max_shieldpoints == 50, "E009 caps overheal shield at 50")
	-- 手动衰减 2 秒（5/s -> 掉 10 -> 40），继续衰减 10 秒归 0 并自动关盾且绝不为负
	WorldManager:update(2.0)
	check(b_ss1.shieldpoints == 40, "E009 decays 50 -> 40 over 2s at 5/s")
	WorldManager:update(10.0)
	check(b_ss1.shieldpoints == 0 and b_ss1.shield_activated == false and b_ss1.max_shieldpoints == 0,
		"E009 decays to 0 (>=0) and cleanly turns off shield when no base shield")
	-- 与 E008 (base 100) 叠加：满血奶推到 150 -> 受击掉 20 到 130 -> 衰减 6s 回到 100 停住并恢复 60 回充
	CustomModifiersMod.apply_mods("k02_shield_on=1;k02_shield_cap=1.0;k02_shield_rate=60;k02_overheal_on=1;k02_overheal_ratio=0.5;k02_overheal_cap=0.5;k02_overheal_decay=0.05")
	WorldManager:update(0.016)
	check(b_ss1.shieldpoints == 100 and b_ss1.max_shieldpoints == 100, "E008+E009 starts at base 100")
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_heal", 200)
	check(b_ss1.shieldpoints == 150 and b_ss1.max_shieldpoints == 150 and b_ss1.shield_regen == 0,
		"E008+E009 overheal pushes shield 100 -> 150 and pauses base regen")
	b_ss1.shieldpoints = 130 -- 模拟受击 20
	WorldManager:update(2.0) -- bonus 30 -> 20 -> total 120
	check(b_ss1.shieldpoints == 120, "E008+E009 damage reduces bonus first then decays 130 -> 120 in 2s")
	WorldManager:update(5.0) -- bonus 归 0 -> 停在 100 且恢复 base regen 60
	check(b_ss1.shieldpoints == 100 and b_ss1.max_shieldpoints == 100 and b_ss1.shield_regen == 60,
		"E008+E009 stops decaying at base 100 and restores base regen 60")
	CustomModifiersMod.apply_mods("reset")
	WorldManager:update(0.016)

	-- ------------------------------------------------------------------------
	-- 测试 10B：K02 复活空投舱出舱门禁（过场/碰撞未恢复/从端同步延迟不开盾、出舱一次开满、跳包不重锁、增援新单位重新等待）
	-- ------------------------------------------------------------------------
	do
		CharacterStateCutscene = CharacterStateCutscene or { name = "CharacterStateCutscene" }
		CharacterStateSeated = CharacterStateSeated or { name = "CharacterStateSeated" }
		CharacterStateDead = CharacterStateDead or { name = "CharacterStateDead" }

		local pod_u = { _alive = true, _owned = true, _comps = { character = true, health = true, shield = true, inventory = true } }
		local pod_hs = make_full_hs(100, -2)
		local pod_shs = make_full_hs(100, -2)
		local pod_ss = make_full_ss(0, 0, math.huge, false)
		local pod_ms = { velocity = { x = 0, y = 0, z = 0 }, move_speed = 0 }
		local pod_inv = { perk = 0, backpack = nil }
		local pod_cs_m = make_cs(pod_ms, pod_inv)
		local pod_cs_s = make_cs(pod_ms, pod_inv)
		-- 刚从空投舱生成：has_spawned 已为 true，但处于 CharacterStateCutscene 且碰撞未开启
		pod_cs_m.current_state = CharacterStateCutscene
		pod_cs_m.collision_enabled = false
		pod_cs_s.collision_enabled = false

		local comps = b_state.entity_manager.component_name_to_contexts
		comps.health.master[pod_u] = { state = pod_hs }
		comps.health.slave[pod_u] = { state = pod_shs }
		comps.shield.master[pod_u] = { state = pod_ss }
		comps.shield.slave[pod_u] = { state = pod_ss }
		comps.character.master[pod_u] = { state = pod_cs_m }
		comps.character.slave[pod_u] = { state = pod_cs_s }
		comps.mover.master[pod_u] = { state = pod_ms }
		comps.mover.slave[pod_u] = { state = pod_ms }
		comps.inventory.master[pod_u] = { state = pod_inv }
		comps.inventory.slave[pod_u] = { state = pod_inv }
		b_state.players[#b_state.players + 1] = { player_go = { exists = function() return true end, get = function() return pod_u end } }

		CustomModifiersMod.apply_mods("k02_shield_on=1;k02_shield_cap=1.5;k02_shield_delay=3;k02_shield_rate=40;k02_overheal_on=1;k02_overheal_ratio=0.5;k02_overheal_cap=0.5")
		WorldManager:update(0.016)
		check(pod_ss.shield_activated == false and pod_ss.shieldpoints == 0 and pod_ss._hb_ctl_spawn_ready == nil,
			"K02 pod gate: E008 does not activate shield while in CharacterStateCutscene with collision off")

		-- 出舱前过量治疗不转盾、也不延后补发
		pod_hs.hitpoints_real = 90; pod_hs.hitpoints = 90
		HealthComponent:command_master(pod_u, { state = pod_hs }, "do_heal", 30)
		check(pod_ss.shield_activated == false and pod_ss.shieldpoints == 0 and pod_ss._hb_ctl_overheal_amt == nil,
			"K02 pod gate: E009 suppresses overheal shield conversion before pod exit")

		-- on_exit 先开碰撞但仍在 CharacterStateCutscene -> 继续等待
		pod_cs_m.collision_enabled = true
		pod_cs_s.collision_enabled = true
		WorldManager:update(0.016)
		check(pod_ss.shield_activated == false and pod_ss.shieldpoints == 0,
			"K02 pod gate: waits while current_state is still CharacterStateCutscene even after collision_enabled=true")

		-- 主端切入 Idle 但从端碰撞晚 1 帧同步 -> 继续等待
		pod_cs_m.current_state = CharacterStateIdle
		pod_cs_s.collision_enabled = false
		WorldManager:update(0.016)
		check(pod_ss.shield_activated == false and pod_ss.shieldpoints == 0,
			"K02 pod gate: waits when slave collision_enabled lags by 1 frame")

		-- 主从碰撞同时就绪且退出过场 -> 首次开盾并一次填满 150（无旧过量补发）
		pod_cs_s.collision_enabled = true
		WorldManager:update(0.016)
		check(pod_ss.shield_activated == true and pod_ss.max_shieldpoints == 150 and pod_ss.shieldpoints == 150
			and pod_ss._hb_ctl_spawn_ready == true,
			"K02 pod gate: activates E008 shield once (150/150) right after cutscene exit & collision ready")

		-- 出舱后受击掉盾 + 跳包临时关闭碰撞 -> 不重新锁出生门禁、也不白嫖回满
		pod_ss.shieldpoints = 80
		pod_cs_m.collision_enabled = false
		pod_cs_s.collision_enabled = false
		WorldManager:update(0.016)
		check(pod_ss.shield_activated == true and pod_ss.shieldpoints == 80,
			"K02 pod gate: post-spawn collision toggle (e.g. jump pack) keeps shield managed without free refill")

		-- 死亡增援换新角色与新护盾组件 -> 重新等待出舱
		local pod_u2 = { _alive = true, _owned = true, _comps = { character = true, health = true, shield = true, inventory = true } }
		local pod_hs2 = make_full_hs(100, -2)
		local pod_ss2 = make_full_ss(0, 0, math.huge, false)
		local pod_cs2_m = make_cs(pod_ms, pod_inv)
		local pod_cs2_s = make_cs(pod_ms, pod_inv)
		pod_cs2_m.current_state = CharacterStateCutscene
		pod_cs2_m.collision_enabled = false
		pod_cs2_s.collision_enabled = false
		comps.health.master[pod_u2] = { state = pod_hs2 }
		comps.health.slave[pod_u2] = { state = pod_hs2 }
		comps.shield.master[pod_u2] = { state = pod_ss2 }
		comps.shield.slave[pod_u2] = { state = pod_ss2 }
		comps.character.master[pod_u2] = { state = pod_cs2_m }
		comps.character.slave[pod_u2] = { state = pod_cs2_s }
		comps.mover.master[pod_u2] = { state = pod_ms }
		comps.mover.slave[pod_u2] = { state = pod_ms }
		comps.inventory.master[pod_u2] = { state = pod_inv }
		comps.inventory.slave[pod_u2] = { state = pod_inv }
		b_state.players[#b_state.players].player_go.get = function() return pod_u2 end
		WorldManager:update(0.016)
		check(pod_ss2.shield_activated == false and pod_ss2.shieldpoints == 0,
			"K02 pod gate: reinforced avatar waits for pod exit independently")
		pod_cs2_m.current_state = CharacterStateIdle
		pod_cs2_m.collision_enabled = true
		pod_cs2_s.collision_enabled = true
		WorldManager:update(0.016)
		check(pod_ss2.shield_activated == true and pod_ss2.shieldpoints == 150,
			"K02 pod gate: reinforced avatar activates shield after landing")

		-- 清理临时测试玩家槽位与状态
		b_state.players[#b_state.players] = nil
		for _, grp in pairs(comps) do
			if type(grp) == "table" then
				if grp.master then grp.master[pod_u] = nil; grp.master[pod_u2] = nil end
				if grp.slave then grp.slave[pod_u] = nil; grp.slave[pod_u2] = nil end
			end
		end
		CustomModifiersMod.apply_mods("reset")
		WorldManager:update(0.016)
	end

	-- ------------------------------------------------------------------------
	-- 测试 11：K02 E010 护盾不防溢出（主端 / 从端预测 / 总线倍率不重复乘 / 阵营筛选 / 逆序包装）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k02_shield_bleed_on=1;k02_shield_bleed_side=both")
	-- 1) 未破盾不溢出
	b_ss1.shield_activated = true; b_ss1.shieldpoints = 50; b_ss1.max_shieldpoints = 50
	local d_nb = { power = 30, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(bp1, { state = b_ss1 }, "do_damage", d_nb)
	check(b_ss1.shieldpoints == 20 and d_nb.power == 0, "E010 non-breaking hit leaves data.power=0")
	-- 2) 破盾溢出（power=200, sp=50, dt=1 -> data.power=150）
	b_ss1.shieldpoints = 50
	local d_br = { power = 200, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(bp1, { state = b_ss1 }, "do_damage", d_br)
	check(b_ss1.shieldpoints == 0 and approx(d_br.power, 150), "E010 break passes remaining 150 power to HealthComponent")
	-- 3) 带 delta_time=0.25（power=400 -> 伤 100 破 30 盾 -> 剩 70 伤 -> power=280）
	b_ss1.shieldpoints = 30
	local d_dt = { power = 400, delta_time = 0.25, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(bp1, { state = b_ss1 }, "do_damage", d_dt)
	check(b_ss1.shieldpoints == 0 and approx(d_dt.power, 280), "E010 divides overflow by delta_time (70/0.25 = 280)")
	-- 4) 叠加总线 2 倍输出伤害（k01_dmg_out=2.0 打敌军）：power=100 -> 乘 2 得 200 破 50 盾剩 150 -> 反推 power=75 -> HealthComponent 乘 2 得 150（总伤严格 200，不重复乘！）
	CustomModifiersMod.apply_mods("k01_dmg_out=2.0;k02_shield_bleed_on=1;k02_shield_bleed_side=both")
	b_sse.shield_activated = true; b_sse.shieldpoints = 50; b_sse.max_shieldpoints = 100
	b_hse.hitpoints_real = 500; b_hse.hitpoints = 500; b_shse.hitpoints = 500
	local d_bus = { power = 100, owner_unit = bp1, attacker_unit = bp1, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(benemy, { state = b_sse }, "do_damage", d_bus)
	check(b_sse.shieldpoints == 0 and approx(d_bus.power, 75), "E010 divides by bus shield mult (150/2=75) to avoid double multiply")
	local hp_dmg_after = HealthComponent:command_master(benemy, { state = b_hse }, "do_damage", d_bus)
	check(approx(hp_dmg_after, 150) and approx(b_hse.hitpoints_real, 350),
		"E010 + Bus 2x deals exact 50(shield)+150(hp)=200 total damage")
	-- 5) 从端预测 filter_slave_command 同样穿透
	CustomModifiersMod.apply_mods("k02_shield_bleed_on=1;k02_shield_bleed_side=enemy")
	b_sse.shieldpoints = 40; b_sse.predicted_shieldpoints = 40
	local d_slv = { power = 100, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:filter_slave_command(benemy, { state = b_sse }, "do_damage", d_slv)
	check(b_sse.predicted_shieldpoints == 0 and approx(d_slv.power, 60),
		"E010 filter_slave_command bleeds remaining 60 power on enemy shield break")
	-- 6) 阵营筛选：enemy 档不让潜兵破盾溢出；player 档只让潜兵溢出
	b_ss1.shieldpoints = 50
	local d_p_skip = { power = 200, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(bp1, { state = b_ss1 }, "do_damage", d_p_skip)
	check(b_ss1.shieldpoints == 0 and d_p_skip.power == 0, "E010 side=enemy skips player shield bleed")
	CustomModifiersMod.apply_mods("k02_shield_bleed_on=1;k02_shield_bleed_side=player")
	b_sse.shieldpoints = 50
	local d_e_skip = { power = 200, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(benemy, { state = b_sse }, "do_damage", d_e_skip)
	check(b_sse.shieldpoints == 0 and d_e_skip.power == 0, "E010 side=player skips enemy shield bleed")
	-- 7) 逆序包装测试（先 C 包装 ShieldComponent，再 B 包装在最外层）：依然守恒 200 总伤
	ShieldComponent = make_shield_comp()
	C._wrap_shield_component(ShieldComponent)
	B.install_hooks()
	CustomModifiersMod.apply_mods("k01_dmg_out=2.0;k02_shield_bleed_on=1;k02_shield_bleed_side=both")
	b_sse.shield_activated = true; b_sse.shieldpoints = 50
	local d_rev = { power = 100, owner_unit = bp1, attacker_unit = bp1, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(benemy, { state = b_sse }, "do_damage", d_rev)
	check(b_sse.shieldpoints == 0 and approx(d_rev.power, 75), "E010 reverse hook order (B outside C) still yields exact power=75")
	-- play_blocked 停用溢出
	PLAY_BLOCKED = true
	b_ss1.shieldpoints = 50
	local d_blk = { power = 200, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(bp1, { state = b_ss1 }, "do_damage", d_blk)
	check(d_blk.power == 0, "E010 play_blocked disables shield bleed")
	PLAY_BLOCKED = false
	b_ss1.shield_activated = false; b_ss1.shieldpoints = 0; b_ss1.max_shieldpoints = 0
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 12：K03 E011 残血狂暴（健康+护盾均算 / 倒地负血钳制 / 分敌我 / 与合体叠乘 / play_blocked）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k03_berserk=1.50")
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100; b_hs1.max_hitpoints = 100
	local d_atk = { owner_unit = bp1, attacker_unit = bp1 }
	check(approx(B.damage_mult(b_state, benemy, d_atk, "health"), 1.0), "E011 full HP gives 1.0x")
	b_hs1.hitpoints_real = 50; b_hs1.hitpoints = 50
	check(approx(B.damage_mult(b_state, benemy, d_atk, "health"), 1.75)
		and approx(B.damage_mult(b_state, benemy, d_atk, "shield"), 1.75),
		"E011 50% HP gives 1.75x on both health and shield")
	b_hs1.hitpoints_real = -40; b_hs1.hitpoints = -40 -- 倒地负血按 0 算 -> 封顶 2.5x
	check(approx(B.damage_mult(b_state, benemy, d_atk, "health"), 2.5), "E011 downed negative HP clamps to 2.5x cap")
	-- 友伤与敌军打潜兵不加成
	check(approx(B.damage_mult(b_state, bp2, d_atk, "health"), 1.0), "E011 does not buff friendly fire")
	check(approx(B.damage_mult(b_state, bp1, { owner_unit = benemy }, "health"), 1.0), "E011 does not buff enemy attacks")
	-- 与合体矩阵 berserk_low_hp 叠乘（50% HP：K03 1.75 × 合体 1.50 = 2.625）
	b_hs1.hitpoints_real = 50; b_hs1.hitpoints = 50; b_shs1.hitpoints = 50
	CustomModifiersMod.apply_mods("k03_berserk=1.50")
	CustomModifiersMod.apply_bindings("all_players:berserk_low_hp:100")
	check(approx(B.damage_mult(b_state, benemy, d_atk, "health"), 1.75 * 1.5),
		"E011 stacks multiplicatively with binding berserk_low_hp")
	PLAY_BLOCKED = true
	check(approx(B.damage_mult(b_state, benemy, d_atk, "health"), 1.0), "E011 play_blocked returns 1.0x")
	PLAY_BLOCKED = false
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100; b_shs1.hitpoints = 100
	CustomModifiersMod.apply_bindings("reset")
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 13：K03 E012 重伤倒地（阈值按最大血量缩放 / 坐车绝不触发 / 倒地死亡鱼跃搬运不触发）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k03_knockdown_on=1;k03_knockdown_thresh=0.30")
	b_cs1.current_state = CharacterStateIdle; b_cs1.is_seated = false; b_cs1.do_knockdown = nil
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100; b_hs1.max_hitpoints = 100; b_shs1.is_downed = false; b_shs1.is_dead = false
	-- 25 伤 < 30 阈值 -> 不倒地
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 25, angle_incidence = 0, angle_hit = 0 })
	check(b_cs1.do_knockdown == nil, "E012 damage below 30% threshold does not knock down")
	-- 35 伤 >= 30 阈值且存活 -> 触发 do_knockdown
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 35, angle_incidence = 0, angle_hit = 0 })
	check(b_cs1.do_knockdown == true, "E012 damage >= 30% max HP triggers do_knockdown")
	-- 血量 200 时阈值为 60（40 不倒，60 倒）
	b_cs1.do_knockdown = nil; b_hs1.max_hitpoints = 200; b_hs1.hitpoints_real = 200; b_hs1.hitpoints = 200
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 40, angle_incidence = 0, angle_hit = 0 })
	check(b_cs1.do_knockdown == nil, "E012 scales threshold with max_hp (40 < 60)")
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 60, angle_incidence = 0, angle_hit = 0 })
	check(b_cs1.do_knockdown == true, "E012 triggers at scaled 60 dmg on 200 max_hp")
	-- 坐车时绝对不发 do_knockdown
	b_cs1.do_knockdown = nil; b_cs1.current_state = CharacterStateSeated; b_cs1.is_seated = true
	b_hs1.max_hitpoints = 100; b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 50, angle_incidence = 0, angle_hit = 0 })
	check(b_cs1.do_knockdown == nil, "E012 NEVER triggers do_knockdown while seated in vehicle")
	b_cs1.is_seated = false
	-- 鱼跃 / 跳包 / 搬运 / 交互中不发 do_knockdown
	for _, st_blk in ipairs({ CharacterStateDodge, CharacterStateJump, CharacterStateCarry, CharacterStateInteract }) do
		b_cs1.do_knockdown = nil; b_cs1.current_state = st_blk
		b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
		HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 50, angle_incidence = 0, angle_hit = 0 })
		check(b_cs1.do_knockdown == nil, "E012 skips knockdown in " .. st_blk.name)
	end
	-- 直接打到倒地（post_hp <= 0）不再补发 do_knockdown
	b_cs1.do_knockdown = nil; b_cs1.current_state = CharacterStateIdle
	b_hs1.hitpoints_real = 40; b_hs1.hitpoints = 40
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 50, angle_incidence = 0, angle_hit = 0 })
	check(b_cs1.do_knockdown == nil, "E012 skips knockdown when hit already downs player")
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100; b_shs1.is_downed = false; b_shs1.is_dead = false
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 14：K03 E013 残血负伤（移速削减 / 拦截冲刺状态与子状态 / 冲刺中踢出 / 回血恢复）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k03_cripple_on=1;k03_cripple_hp=0.50;k03_cripple_slow=0.30;k03_cripple_no_sprint_on=1")
	b_hs1.hitpoints_real = 60; b_hs1.hitpoints = 60; b_hs1.max_hitpoints = 100
	local ctx_sp = { state = b_cs1, settings = { character_info = { move_speed_jog = 4, rotation_speed = 0.0005 } } }
	b_cs1.current_state = CharacterStateWalk; b_cs1.new_state = nil
	b_cs1.current_substate = CharacterSubstateJog; b_cs1.new_substate = nil
	b_cs1.input.movement = { x = 1, y = 0, z = 0 }
	check(approx(B.speed_mult(b_state, bp1), 1.0), "E013 above 50% HP has speed_mult=1.0")
	CharacterStateMachine.change_state(bp1, ctx_sp, CharacterStateSprint)
	check(b_cs1.new_state == CharacterStateSprint, "E013 above 50% HP allows entering CharacterStateSprint")
	-- 跌破 50% 血线（40/100）
	b_hs1.hitpoints_real = 40; b_hs1.hitpoints = 40
	check(approx(B.speed_mult(b_state, bp1), 0.70), "E013 below 50% HP reduces speed_mult to 0.70")
	-- 拦截 CharacterStateSprint（在 Idle 按冲刺+移动 -> 重定向到 Walk，不卡死）
	b_cs1.current_state = CharacterStateIdle; b_cs1.new_state = nil
	CharacterStateMachine.change_state(bp1, ctx_sp, CharacterStateSprint)
	check(b_cs1.new_state == CharacterStateWalk, "E013 redirects Sprint -> Walk from Idle when moving")
	-- 拦截 CharacterSubstateSprint（换弹/切枪中 -> 重定向到 Jog 并设为 jog 移速）
	b_cs1.current_substate = CharacterSubstateIdle; b_cs1.new_substate = nil; b_cs1.wanted_move_speed = 7
	CharacterSubstateMachine.change_state(bp1, ctx_sp, CharacterSubstateSprint)
	check(b_cs1.new_substate == CharacterSubstateJog and b_cs1.wanted_move_speed == 4,
		"E013 redirects SubstateSprint -> SubstateJog with jog speed")
	-- 已在冲刺中跌破血线 -> cc_post 置 sprint_state = "done" 走原版退出路径（不触碰 new_state/new_substate）
	b_cs1.current_state = CharacterStateSprint; b_cs1.current_substate = CharacterSubstateSprint
	b_cs1.sprint_state = "sprint"; b_cs1.new_state = nil; b_cs1.new_substate = nil
	CharacterComponent:update_masters({ [bp1] = ctx_sp }, 0.016)
	check(b_cs1.sprint_state == "done" and b_cs1.new_state == nil and b_cs1.new_substate == nil,
		"E013 kicks active sprinter out via vanilla sprint_state='done' without assert risk")
	-- 关掉禁冲刺开关：移速仍 0.70，但允许冲刺
	CustomModifiersMod.apply_mods("k03_cripple_on=1;k03_cripple_hp=0.50;k03_cripple_slow=0.30;k03_cripple_no_sprint_on=0")
	b_cs1.current_state = CharacterStateWalk; b_cs1.new_state = nil
	CharacterStateMachine.change_state(bp1, ctx_sp, CharacterStateSprint)
	check(approx(B.speed_mult(b_state, bp1), 0.70) and b_cs1.new_state == CharacterStateSprint,
		"E013 with no_sprint=false keeps slow=0.70 while allowing sprint")
	-- 回血到 50% 以上立刻恢复
	CustomModifiersMod.apply_mods("k03_cripple_on=1;k03_cripple_hp=0.50;k03_cripple_slow=0.30;k03_cripple_no_sprint_on=1")
	b_hs1.hitpoints_real = 55; b_hs1.hitpoints = 55; b_cs1.new_state = nil
	CharacterStateMachine.change_state(bp1, ctx_sp, CharacterStateSprint)
	check(approx(B.speed_mult(b_state, bp1), 1.0) and b_cs1.new_state == CharacterStateSprint,
		"E013 immediately restores speed and sprint when healed >= threshold")
	b_cs1.current_state = CharacterStateIdle; b_cs1.current_substate = CharacterSubstateIdle; b_cs1.new_state = nil; b_cs1.new_substate = nil
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 15：K03 E014 位移保险丝（启用 / 冷却覆写与共享表必还原 / 原生天赋保护 / 坐车禁强开）
	-- ------------------------------------------------------------------------
	local shared_tsi = { cooldown = 35 }
	CustomModifiersMod.apply_mods("k03_tp_on=1;k03_tp_cd=12")
	WorldManager:update(0.016)
	check(b_ts1.enable_teleport_shield == true and b_ts1.cooldown_timer == 12,
		"E014 enables teleport_shield on normal player and lowers initial 35s cooldown to 12s")
	-- 触发致死瞬移后冷却写 12s，且共享 teleport_shield_info.cooldown 还原为 35
	b_ts1.teleport_shield_activated = true
	TeleportShieldComponent:on_damage_taken(bp1, { state = b_ts1, settings = { teleport_shield_info = shared_tsi } }, 150, {})
	check(b_ts1.cooldown_timer == 12 and shared_tsi.cooldown == 35,
		"E014 sets post-trigger cooldown=12 and restores shared teleport_shield_info.cooldown=35")
	-- 抛错也必还原共享表
	THROW_TS_ODT = true
	local ok_ts_err = pcall(TeleportShieldComponent.on_damage_taken, TeleportShieldComponent, bp1, { state = b_ts1, settings = { teleport_shield_info = shared_tsi } }, 150, {})
	THROW_TS_ODT = false
	check(not ok_ts_err and shared_tsi.cooldown == 35, "E014 restores shared cooldown=35 even when on_damage_taken throws")
	-- 上车 temp_disable 后，tick 绝不强行 enable
	EntityAux.queue_command_master(bp1, "teleport_shield", "temp_disable")
	b_cs1.is_seated = true
	WorldManager:update(0.016)
	check(b_ts1.enable_teleport_shield == false and b_ts1.disabled_temp == true,
		"E014 never force-enables teleport_shield while seated / temp_disabled")
	b_cs1.is_seated = false
	EntityAux.queue_command_master(bp1, "teleport_shield", "temp_enable")
	-- 关掉（或 play_blocked）：只关普通潜兵 bp1，绝不关带原版天赋的 bp2
	CustomModifiersMod.apply_mods("k03_tp_on=0")
	WorldManager:update(0.016)
	check(b_ts1.enable_teleport_shield == false and b_ts1.teleport_shield_activated == false,
		"E014 off disables granted player teleport_shield")
	check(b_ts2.enable_teleport_shield == true,
		"E014 off preserves native perk_teleport_shield player")
	-- 关掉后 bp2 触发瞬移回到原版 35 秒冷却
	TeleportShieldComponent:on_damage_taken(bp2, { state = b_ts2, settings = { teleport_shield_info = shared_tsi } }, 150, {})
	check(b_ts2.cooldown_timer == 35, "E014 off returns native perk player to vanilla 35s cooldown")
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 16：K03 E015 挨打乱闪现（真掉血传送 / 距离±2m / 冷却 / 状态排除 / 悬崖与碰撞体拒传 / 不碰 TeleportShield）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k03_blink_on=1;k03_blink_chance=1.0;k03_blink_dist=6.0;k03_blink_cd=1.5")
	SIM_TIME = 100.0
	b_cs1.current_state = CharacterStateIdle; b_cs1.is_seated = false
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
	local ts1_snap_en, ts1_snap_cd = b_ts1.enable_teleport_shield, b_ts1.cooldown_timer
	local tp_before = count_cmd(bp1, "mover", "position_teleport")
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 1, "E015 queues mover position_teleport on real HP loss")
	local last_tp = find_last_cmd(bp1, "mover", "position_teleport")
	local blink_d = math.sqrt((last_tp.arg.x - bp1.x) ^ 2 + (last_tp.arg.y - bp1.y) ^ 2)
	check(blink_d >= 3.99 and blink_d <= 8.01, "E015 blink landing distance within 6.0 +/- 2.0m: got " .. tostring(blink_d))
	check(b_ts1.enable_teleport_shield == ts1_snap_en and b_ts1.cooldown_timer == ts1_snap_cd,
		"E015 does not touch TeleportShieldComponent fields")
	-- 冷却期内不连传
	SIM_TIME = 100.5
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 1, "E015 respects cooldown (0.5s < 1.5s)")
	-- 冷却结束后，0 伤（未掉血）不传
	SIM_TIME = 102.0
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 0, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 1, "E015 does not blink on 0 damage")
	-- 坐车 / 搬运 / 撤离 / 交互中绝不闪现
	for _, st_nb in ipairs({ CharacterStateSeated, CharacterStateCarry, CharacterStateExtract, CharacterStateInteract }) do
		b_cs1.current_state = st_nb
		b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
		HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
		check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 1, "E015 skips blink in " .. st_nb.name)
	end
	b_cs1.current_state = CharacterStateIdle
	-- 落点为悬崖（z=-5）或碰撞体放不下（mover_fits_at=false）时拒传
	RAY_Z = -5.0
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 1, "E015 refuses cliff landing (z=-5)")
	RAY_Z = 0.0; MOVER_FITS = false; SIM_TIME = 103.0
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 1, "E015 refuses blocked landing (mover_fits_at=false)")
	MOVER_FITS = true; SIM_TIME = 104.0
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 10, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "mover", "position_teleport") == tp_before + 2, "E015 blinks again once safe ground & cooldown ready")
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 17：K03 E016 易燃体质（爆炸引火分敌我 / 燃烧时长倍率不改共享模板 / 多次翻滚计数且趴地不算 / 抛错必还原）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k03_flammable_on=1;k03_burn_expl_on=1;k03_burn_dur=2.0;k03_burn_rolls=2")
	SIM_TIME = 200.0
	local st_cmds0 = count_cmd(bp1, "status", "add_status")
	local st_ecmds0 = count_cmd(benemy, "status", "add_status")
	-- 爆炸发生于 (10, 10) 半径 5m -> 命中潜兵 bp1（无 surface_effect_info、无 delta_time、angle_incidence=0）-> 引火 regular_burn
	ExplosionManager:do_explosion(nil, { x = 10, y = 10, z = 0 }, { blast_radius = 5 })
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 15, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "status", "add_status") == st_cmds0 + 1, "E016 ignites player on explosion damage")
	local last_ign = find_last_cmd(bp1, "status", "add_status")
	check(type(last_ign.arg) == "table" and last_ign.arg.status_effect == "regular_burn",
		"E016 adds vanilla regular_burn status template")
	-- 敌军吃同样爆炸绝不被 E016 引燃
	HealthComponent:command_master(benemy, { state = b_hse }, "do_damage", { power = 15, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(benemy, "status", "add_status") == st_ecmds0, "E016 NEVER ignites enemies")
	-- 普通子弹（带 surface_effect_info）或近战（damage_type="melee"）不引火
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 15, angle_incidence = 0, surface_effect_info = {} })
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 15, angle_incidence = 0, damage_type = "melee" })
	check(count_cmd(bp1, "status", "add_status") == st_cmds0 + 1, "E016 ignores bullet and melee damage")
	-- 关掉爆炸余波引火开关 -> 不引火
	CustomModifiersMod.apply_mods("k03_flammable_on=1;k03_burn_expl_on=0;k03_burn_dur=2.0;k03_burn_rolls=2")
	ExplosionManager:do_explosion(nil, { x = 10, y = 10, z = 0 }, { blast_radius = 5 })
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", { power = 15, angle_incidence = 0, angle_hit = 0 })
	check(count_cmd(bp1, "status", "add_status") == st_cmds0 + 1, "E016 respects k03_burn_expl_on=false")
	CustomModifiersMod.apply_mods("k03_flammable_on=1;k03_burn_expl_on=1;k03_burn_dur=2.0;k03_burn_rolls=2")

	-- 燃烧时长倍率：仅改潜兵实例 timer (5*2=10)，绝不改共享模板 (仍为 5)，敌军实例仍为 5
	local burn_p = { name = "burn", element = "fire" }
	local burn_e = { name = "burn", element = "fire" }
	StatusSettings.burn.activate_master(bp1, nil, burn_p, { status_effects = {} }, StatusTemplateSettings.regular_burn)
	StatusSettings.burn.activate_master(benemy, nil, burn_e, { status_effects = {} }, StatusTemplateSettings.regular_burn)
	check(approx(burn_p.timer, 10.0) and StatusTemplateSettings.regular_burn.duration == 5 and approx(burn_e.timer, 5.0),
		"E016 scales player burn instance timer to 10s without mutating shared template or enemy burn")

	-- 翻滚灭火次数（need=2）：
	-- 1) 趴着没起跳（is_dodging=true 但 dodge 次数=0）-> 不灭，且调用后 is_dodging 还原为 true
	b_shs1.is_dodging = true
	StatusSettings.burn.update_master(bp1, nil, {}, burn_p, 0.25)
	check(not burn_p.remove and b_shs1.is_dodging == true,
		"E016 lying prone (is_dodging=true without dive) does not extinguish and restores is_dodging")
	-- 2) 第 1 次起跳鱼跃 + 趴在地上连跑多帧 -> 仍未灭
	CharacterStateDodge.on_enter(bp1, { state = {} })
	StatusSettings.burn.update_master(bp1, nil, {}, burn_p, 0.25)
	StatusSettings.burn.update_master(bp1, nil, {}, burn_p, 0.25)
	check(not burn_p.remove and b_shs1.is_dodging == true,
		"E016 1st dive + staying prone still does not extinguish when k03_burn_rolls=2")
	-- 3) update_master 抛错时 is_dodging 也必还原为 true
	THROW_BURN_UPD = true
	local ok_bu = pcall(StatusSettings.burn.update_master, bp1, nil, {}, burn_p, 0.25)
	THROW_BURN_UPD = false
	check(not ok_bu and b_shs1.is_dodging == true, "E016 restores is_dodging=true even if burn.update_master throws")
	-- 4) 第 2 次起跳鱼跃 -> 灭火
	CharacterStateDodge.on_enter(bp1, { state = {} })
	StatusSettings.burn.update_master(bp1, nil, {}, burn_p, 0.25)
	check(burn_p.remove == true, "E016 2nd dive extinguishes burn when k03_burn_rolls=2")
	-- 5) 关掉易燃体质（或 play_blocked）-> 立刻回到原版 1 次 is_dodging 灭火
	local burn_p2 = { name = "burn", element = "fire" }
	StatusSettings.burn.activate_master(bp1, nil, burn_p2, { status_effects = {} }, StatusTemplateSettings.regular_burn)
	PLAY_BLOCKED = true
	b_shs1.is_dodging = true
	StatusSettings.burn.update_master(bp1, nil, {}, burn_p2, 0.25)
	check(burn_p2.remove == true, "E016 play_blocked immediately reverts to vanilla is_dodging extinguish")
	PLAY_BLOCKED = false
	b_shs1.is_dodging = false

	-- 6) request_do_damage（联机队友手雷爆炸）引火 + better_gear 旁路 activate_master 时 update_master 首帧兜底延燃
	CustomModifiersMod.apply_mods("k03_flammable_on=1;k03_burn_expl_on=1;k03_burn_dur=2.0;k03_burn_rolls=2")
	local st_req0 = count_cmd(bp1, "status", "add_status")
	ExplosionManager:do_explosion(nil, { x = 10, y = 10, z = 0 }, { blast_radius = 5 })
	b_hs1.requested_damage = { [bp2] = { predicted_damage_data = { angle_incidence = 0, attacker_unit = bp2, owner_unit = bp2 } } }
	HealthComponent:command_master(bp1, { state = b_hs1 }, "request_do_damage", { owner_unit = bp2, damage_hitpoints = 15 })
	check(count_cmd(bp1, "status", "add_status") == st_req0 + 1, "E016 ignites player on online teammate grenade request_do_damage")
	b_hs1.requested_damage = nil; b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100
	local burn_bypass = { name = "burn", element = "fire", timer = 5.0, active = true, health_state = b_shs1 }
	b_shs1.is_dodging = true
	StatusSettings.burn.update_master(bp1, nil, {}, burn_bypass, 0.5)
	check(not burn_bypass.remove and approx(burn_bypass.timer, 9.5) and b_shs1.is_dodging == true,
		"E016 update_master fallback scales timer (5*2-0.5=9.5) and guards rolls when activate_master bypassed")
	b_shs1.is_dodging = false

	-- 7) 组合联动（E008 天生盾 + E010 破盾溢出 + E012 重伤倒地 + E015 闪现 + E016 爆炸引火）+ 顶墙移动不算静止 + HellBoxAlive 关掉还原
	CustomModifiersMod.apply_mods("k02_regen_mode=still;k02_still_delay=0.2;k02_shield_on=1;k02_shield_cap=0.5;k02_shield_bleed_on=1;k02_shield_bleed_side=both;k03_knockdown_on=1;k03_knockdown_thresh=0.30;k03_blink_on=1;k03_blink_cd=1.0;k03_flammable_on=1;k03_burn_expl_on=1;k03_tp_on=1;k03_tp_cd=12")
	SIM_TIME = 300.0
	b_hs1.hitpoints_real = 100; b_hs1.hitpoints = 100; b_hs1.max_hitpoints = 100; b_shs1.is_downed = false; b_shs1.is_dead = false
	b_cs1.current_state = CharacterStateIdle; b_cs1.is_seated = false; b_cs1.do_knockdown = nil
	b_ms1.velocity = { x = 0, y = 0, z = 0 }; b_cs1.input.movement = { x = 1, y = 0, z = 0 }
	WorldManager:update(0.5)
	check(approx(b_hs1.hitpoints_decay, 0), "E007 pressing movement input against wall (velocity=0) is not still")
	b_cs1.input.movement = { x = 0, y = 0, z = 0 }
	-- 一次 90 威力爆炸打破 50 盾，溢出 40 伤害进入血条 -> 同时触发重伤倒地(40>=30)、闪现、爆炸引火
	local combo_tp0 = count_cmd(bp1, "mover", "position_teleport")
	local combo_st0 = count_cmd(bp1, "status", "add_status")
	ExplosionManager:do_explosion(nil, { x = 10, y = 10, z = 0 }, { blast_radius = 6 })
	local d_combo = { power = 90, angle_incidence = 0, angle_hit = 0 }
	ShieldComponent:command_master(bp1, { state = b_ss1 }, "do_damage", d_combo)
	check(b_ss1.shieldpoints == 0 and approx(d_combo.power, 40), "Combo E008+E010 breaks 50 shield and bleeds 40 power")
	HealthComponent:command_master(bp1, { state = b_hs1 }, "do_damage", d_combo)
	check(approx(b_hs1.hitpoints_real, 60) and b_cs1.do_knockdown == true
		and count_cmd(bp1, "mover", "position_teleport") == combo_tp0 + 1
		and count_cmd(bp1, "status", "add_status") == combo_st0 + 1,
		"Combo E010->Health triggers exact 40 HP loss + E012 knockdown + E015 blink + E016 ignite")
	-- HellBoxAlive 关掉 -> 护盾/回血/位移保险丝全部自动放回，SH-20 与原生位移天赋保留
	HellBoxAlive._on = false
	WorldManager:update(0.016)
	check(b_ss1.shield_activated == false and b_ss2.shield_activated == true and b_ss2.max_shieldpoints == 100
		and approx(b_hs1.hitpoints_decay, -2) and b_ts1.enable_teleport_shield == false and b_ts2.enable_teleport_shield == true,
		"HellBoxAlive off cleanly restores E007/E008/E014 while preserving SH-20 and native perk_teleport_shield")
	HellBoxAlive._on = true

	-- 跨局/退出清理所有 B 部分缓存表
	StateGame:on_exit()
	check(next(C._blink_cd) == nil and next(C._dodge_seq) == nil and next(C._recent_explosions) == nil and next(C._sc_bleed_stack) == nil,
		"StateGame.on_exit clears all Part B per-session caches cleanly")
	CustomModifiersMod.apply_mods("reset")
end

-- ============================================================================
-- 部分 C 离线检查：K04（E017～E022）+ K05（E023～E028）+ hellbox_jump_fix 联动
-- ============================================================================
do
	-- 补全部分 C 所需的数学 / 向量 / 单位 / 射线 / 组件桩
	local vec_mt
	vec_mt = {
		__add = function(a, b) return setmetatable({ x = (a.x or 0) + (b.x or 0), y = (a.y or 0) + (b.y or 0), z = (a.z or 0) + (b.z or 0) }, vec_mt) end,
		__sub = function(a, b) return setmetatable({ x = (a.x or 0) - (b.x or 0), y = (a.y or 0) - (b.y or 0), z = (a.z or 0) - (b.z or 0) }, vec_mt) end,
		__mul = function(a, s)
			if type(a) == "number" then a, s = s, a end
			return setmetatable({ x = (a.x or 0) * s, y = (a.y or 0) * s, z = (a.z or 0) * s }, vec_mt)
		end,
		__div = function(a, s) return setmetatable({ x = (a.x or 0) / s, y = (a.y or 0) / s, z = (a.z or 0) / s }, vec_mt) end,
		__unm = function(a) return setmetatable({ x = -(a.x or 0), y = -(a.y or 0), z = -(a.z or 0) }, vec_mt) end,
	}
	local function mkv(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec_mt) end

	Vector3 = setmetatable({
		zero = function() return mkv(0, 0, 0) end,
		up = function() return mkv(0, 0, 1) end,
		length_squared = function(v) return (v.x or 0) * (v.x or 0) + (v.y or 0) * (v.y or 0) + (v.z or 0) * (v.z or 0) end,
		length = function(v) return math.sqrt((v.x or 0) * (v.x or 0) + (v.y or 0) * (v.y or 0) + (v.z or 0) * (v.z or 0)) end,
		distance = function(a, b)
			local dx, dy, dz = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), (a.z or 0) - (b.z or 0)
			return math.sqrt(dx * dx + dy * dy + dz * dz)
		end,
	}, { __call = function(_, x, y, z) return mkv(x, y, z) end })

	Vector3Aux = {
		unbox = function(t) return mkv(t.x or 0, t.y or 0, t.z or 0) end,
		box = function(dst, v) dst.x, dst.y, dst.z = v.x or 0, v.y or 0, v.z or 0; return dst end,
	}

	Quaternion = setmetatable({
		identity = function() return { fx = 0, fy = 1, fz = 0 } end,
		forward = function(q) return mkv((type(q) == "table" and q.fx) or 0, (type(q) == "table" and q.fy) or 1, (type(q) == "table" and q.fz) or 0) end,
		look = function(v)
			local l = math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2)
			if l > 1e-4 then return { fx = (v.x or 0) / l, fy = (v.y or 0) / l, fz = 0 } end
			return { fx = 0, fy = 1, fz = 0 }
		end,
	}, { __call = function() return { fx = 0, fy = 1, fz = 0 } end })

	math.round = function(x) return math.floor(x + 0.5) end
	weak_reference = function(v) return { value = v } end

	StatusTemplateSettings.flashbang_stun = { duration = 3, element = "generic_stun", status_name = "stun" }

	-- 扩展状态类表（覆盖 K04/K05 全部涉及的状态）
	CharacterStateIdle = CharacterStateIdle or { name = "CharacterStateIdle" }
	CharacterStateWalk = CharacterStateWalk or { name = "CharacterStateWalk" }
	CharacterStateAim = CharacterStateAim or { name = "CharacterStateAim" }
	CharacterStateAimWalk = CharacterStateAimWalk or { name = "CharacterStateAimWalk" }
	CharacterStateFire = CharacterStateFire or { name = "CharacterStateFire" }
	CharacterStateWalkFire = CharacterStateWalkFire or { name = "CharacterStateWalkFire" }
	CharacterStateAimFire = CharacterStateAimFire or { name = "CharacterStateAimFire" }
	CharacterStateAimWalkFire = CharacterStateAimWalkFire or { name = "CharacterStateAimWalkFire" }
	CharacterStateSprint = CharacterStateSprint or { name = "CharacterStateSprint" }
	CharacterStateReload = CharacterStateReload or { name = "CharacterStateReload" }
	CharacterStateMelee = CharacterStateMelee or { name = "CharacterStateMelee" }
	CharacterStateSeated = CharacterStateSeated or { name = "CharacterStateSeated" }
	CharacterStateDead = CharacterStateDead or { name = "CharacterStateDead" }
	CharacterStateExtract = CharacterStateExtract or { name = "CharacterStateExtract" }
	CharacterStateCarry = CharacterStateCarry or { name = "CharacterStateCarry" }
	CharacterStateStratagems = CharacterStateStratagems or { name = "CharacterStateStratagems" }
	CharacterStateMap = CharacterStateMap or { name = "CharacterStateMap" }
	CharacterStateTeleport = CharacterStateTeleport or { name = "CharacterStateTeleport" }
	CharacterStateInteractObjective = CharacterStateInteractObjective or { name = "CharacterStateInteractObjective" }
	CharacterStateDownedCrawl = CharacterStateDownedCrawl or { name = "CharacterStateDownedCrawl" }
	CharacterSubstateIdle = CharacterSubstateIdle or { name = "CharacterSubstateIdle" }
	CharacterSubstateJog = CharacterSubstateJog or { name = "CharacterSubstateJog" }
	CharacterSubstateSprint = CharacterSubstateSprint or { name = "CharacterSubstateSprint" }
	CharacterSubstateCrawl = CharacterSubstateCrawl or { name = "CharacterSubstateCrawl" }

	local C_LOG = {}
	local RPC_LOG = {}
	local CAN_JUMP_RET = false
	local THROW_CC_UM = false
	local THROW_INV_CM = false
	local THROW_INV_UM = false
	local LAST_CC_SEEN_STAM = nil
	local LAST_CC_SEEN_REC = nil
	local LAST_INV_CM_DUR = nil
	local LAST_INV_UM_DUR = nil
	local LAST_JUMP_RAY_DIST = nil
	local LAST_ANIM_VAR = nil

	-- 构造本部分角色 / 敌军 / 载具 / 背包 / 武器实体
	local cp1 = {
		_alive = true, _owned = true, x = 0, y = 0, _rot = { fx = 0, fy = 1, fz = 0 },
		_comps = { character = true, health = true, shield = true, mover = true, inventory = true, status = true, customization = true, input = true },
	}
	local cp_remote = {
		_alive = true, _owned = false, _peer = "peer_2", x = 0, y = 0, _rot = { fx = 0, fy = 1, fz = 0 },
		_comps = { character = true, health = true, mover = true, inventory = true },
	}
	local cveh = {
		_alive = true, _owned = true, x = 50, y = 50,
		_comps = { vehicle = true, mover = true },
	}
	local ce_small_local = {
		_alive = true, _owned = true, x = 0, y = 1.0,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.4, heavy = false, enemy_info = { enemy_name = "bug_scout", enemy_type = "bug_scout" } },
	}
	local ce_small_remote = {
		_alive = true, _owned = false, _peer = "peer_host", x = 0.1, y = 1.1,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.4, heavy = false, enemy_info = { enemy_name = "cyborg_squadleader", enemy_type = "cyborg_squadleader" } },
	}
	local ce_behind = {
		_alive = true, _owned = true, x = 0, y = -1.0,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.4, heavy = false, enemy_info = { enemy_name = "bug_scout", enemy_type = "bug_scout" } },
	}
	local ce_far = {
		_alive = true, _owned = true, x = 0, y = 4.0,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.4, heavy = false, enemy_info = { enemy_name = "bug_scout", enemy_type = "bug_scout" } },
	}
	local ce_heavy_flag = {
		_alive = true, _owned = true, x = 0, y = 1.0,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.8, heavy = true, enemy_info = { enemy_name = "custom_heavy" } },
	}
	local ce_heavy_name = {
		_alive = true, _owned = true, x = 0, y = 1.0,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.8, enemy_info = { enemy_name = "cyborg_hulk", enemy_type = "cyborg_hulk" } },
	}
	local ce_heavy_hp = {
		_alive = true, _owned = true, x = 0, y = 1.0,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.5, health_info = { health = 1200 } },
	}
	local ce_dead = {
		_alive = true, _owned = true, x = 0, y = 0.8,
		_comps = { enemy = true, health = true, status = true },
		_settings = { unit_radius = 0.4, heavy = false, enemy_info = { enemy_name = "bug_scout" } },
	}

	local c_bp_jump = { _alive = true, _owned = true, _comps = { ammo_backpack = true, backpack = true } }
	local c_bs_jump = { num_uses = 60, float_num_uses = 60, backpack_info = { num_uses_max = 60, uses_per_unit = 0.2, enables_jump = true } }
	local c_bp_rr = { _alive = true, _owned = true, _is_a = "rr_pack", _comps = { ammo_backpack = true, backpack = true } }
	local c_bs_rr = { num_uses = 4, float_num_uses = 4, backpack_info = { num_uses_max = 6, uses_per_unit = 1 } }

	-- 各类型武器与状态
	local w_rifle = { _alive = true, _owned = true, _comps = { firearm = true, weapon = true } }
	local ws_rifle = { rounds = 10, magazine_capacity = 30, num_mags = 3, magazines_max = 6, infinite_mags = false, turn_speed_reload = 0.8, weapon_info = { magazine_capacity = 30, magazines_max = 6 } }
	local w_flame = { _alive = true, _owned = true, _comps = { flameweapon = true, weapon = true } }
	local ws_flame = { rounds = 50, magazine_capacity = 100, num_mags = 2, magazines_max = 4, weapon_info = { magazine_capacity = 100, magazines_max = 4 } }
	local w_eat17 = { _alive = true, _owned = true, _comps = { launcher = true, weapon = true } }
	local ws_eat17 = { rounds = 0, magazine_capacity = 1, num_mags = 0, magazines_max = 0, weapon_info = { magazine_capacity = 1, magazines_max = 0 } }
	local w_rr = { _alive = true, _owned = true, _comps = { launcher = true, weapon = true } }
	local ws_rr = { rounds = 0, magazine_capacity = 1, num_mags = 0, magazines_max = 0, assisted_reload = true, attributes = { self_reload_required_item = "rr_pack" }, weapon_info = { magazine_capacity = 1 } }
	local w_laser = { _alive = true, _owned = true, _comps = { beamweapon = true, weapon = true } }
	local ws_laser = { heat = 0.6, overheated = false, num_mags = 2, weapon_info = {} }
	local w_arc = { _alive = true, _owned = true, _comps = { arcweapon = true, weapon = true } }
	local w_saber = { _alive = true, _owned = true, _comps = { meleeweapon = true, weapon = true } }
	local w_c4 = { _alive = true, _owned = true, _comps = { throwable_weapon = true, weapon = true } }
	local w_rep80 = { _alive = true, _owned = true, _comps = { healbeam = true, weapon = true } }

	local c_ms1 = {
		acceleration = 100, deceleration = 100, deceleration_sideward = nil,
		constant_movement = false, velocity = { x = 0, y = 0, z = 0 }, movement = { x = 0, y = 1, z = 0 }, move_speed = 0,
	}
	local c_ms_veh = { acceleration = 30, deceleration = 40, deceleration_sideward = 20, constant_movement = false }
	local c_inv1 = { current_weapon = w_rifle, backpack = c_bp_jump, switch_timer = 0 }
	local c_inv_info = { switch_weapon_duration = 0.5 }
	local c_hs1 = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, is_dead = false, is_downed = false, is_dodging = false, armor_min = 0, armor_max = 0, constitution = -100 }
	local c_ss1 = { shield_activated = true, shieldpoints = 100, max_shieldpoints = 100, armor_min = 0, armor_max = 0 }
	local c_cs1 = {
		current_state = CharacterStateIdle, current_substate = CharacterSubstateIdle,
		new_state = nil, new_substate = nil,
		sprint_stamina = 5.0, sprint_state = nil, infinite_stamina = false,
		dive_timer = 0, dive_get_up = false, wanted_move_speed = 4.0,
		forced_rotation_speed = nil,
		is_seated = false, current_seat_unit = nil, current_carry_unit = nil, carry_is_firing = false,
		carry_is_map = false, has_extracted = false, interactor_state = { busy = false },
		mover_state = c_ms1, inventory_state = c_inv1, health_state = c_hs1,
		current_weapon = w_rifle,
		input = { movement = { x = 0, y = 0, z = 0 }, aim = { x = 0, y = 0, z = 0 }, dodge = false },
	}
	local c_cs_remote_s = { current_state = CharacterStateDodge, dive_timer = 0.1 }
	local c_ci = {
		sprint_stamina = 5.0,
		move_speed_jog = 4.0,
		move_speed_sprint = 6.5,
		move_speed_sprint_max = 7.0,
		move_speed_crawl = 1.5,
		move_speed_dive = 10.0,
		rotation_speed = 0.0005,
		rotation_speed_sprint = 0.05,
		rotation_speed_carry = 0.01,
		rotation_speed_crawl = 0.2,
		dive_duration = 0.8,
		dive_movement_duration = 0.4,
		dive_recovery_duration = 1.0,
	}

	local c_enemy_hs = {
		[ce_small_local] = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, is_dead = false },
		[ce_small_remote] = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, is_dead = false },
		[ce_behind] = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, is_dead = false },
		[ce_far] = { hitpoints = 100, hitpoints_real = 100, max_hitpoints = 100, is_dead = false },
		[ce_heavy_flag] = { hitpoints = 500, hitpoints_real = 500, max_hitpoints = 500, is_dead = false },
		[ce_heavy_name] = { hitpoints = 500, hitpoints_real = 500, max_hitpoints = 500, is_dead = false },
		[ce_heavy_hp] = { hitpoints = 1200, hitpoints_real = 1200, max_hitpoints = 1200, is_dead = false },
		[ce_dead] = { hitpoints = 0, hitpoints_real = 0, max_hitpoints = 100, is_dead = true },
	}

	local c_status_comp = {
		trigger_rpc_event_to = function(self, peer, rpc_name, target, tpl_name, atk, own)
			RPC_LOG[#RPC_LOG + 1] = { peer = peer, rpc = rpc_name, target = target, tpl = tpl_name, atk = atk, own = own }
		end,
	}

	local function mk_player_slot(av)
		return { player_go = { exists = function() return true end, get = function(_, k) return k == "avatar_unit" and av or nil end } }
	end

	local c_state = {
		is_server = true,
		generated_level = { id = 999 },
		players = { mk_player_slot(cp1), mk_player_slot(cp_remote) },
		entity_manager = {
			components = { status = c_status_comp },
			component_name_to_contexts = {
				character = {
					master = { [cp1] = { state = c_cs1, settings = { character_info = c_ci } } },
					slave = { [cp1] = { state = c_cs1 }, [cp_remote] = { state = c_cs_remote_s } },
				},
				health = {
					master = { [cp1] = { state = c_hs1 }, [ce_small_local] = { state = c_enemy_hs[ce_small_local] }, [ce_dead] = { state = c_enemy_hs[ce_dead] } },
					slave = {
						[cp1] = { state = c_hs1 }, [cp_remote] = { state = { hitpoints = 100, max_hitpoints = 100, is_dead = false } },
						[ce_small_local] = { state = c_enemy_hs[ce_small_local] }, [ce_small_remote] = { state = c_enemy_hs[ce_small_remote] },
						[ce_behind] = { state = c_enemy_hs[ce_behind] }, [ce_far] = { state = c_enemy_hs[ce_far] },
						[ce_heavy_flag] = { state = c_enemy_hs[ce_heavy_flag] }, [ce_heavy_name] = { state = c_enemy_hs[ce_heavy_name] },
						[ce_heavy_hp] = { state = c_enemy_hs[ce_heavy_hp] }, [ce_dead] = { state = c_enemy_hs[ce_dead] },
					},
				},
				shield = {
					master = { [cp1] = { state = c_ss1 } },
					slave = { [cp1] = { state = c_ss1 } },
				},
				mover = {
					master = { [cp1] = { state = c_ms1 }, [cveh] = { state = c_ms_veh } },
					slave = { [cp1] = { state = c_ms1 } },
				},
				inventory = {
					master = { [cp1] = { state = c_inv1, settings = { inventory_info = c_inv_info } } },
					slave = { [cp1] = { state = c_inv1 } },
				},
				ammo_backpack = {
					master = { [c_bp_jump] = { state = c_bs_jump }, [c_bp_rr] = { state = c_bs_rr } },
					slave = { [c_bp_jump] = { state = c_bs_jump }, [c_bp_rr] = { state = c_bs_rr } },
				},
				firearm = { master = { [w_rifle] = { state = ws_rifle } }, slave = {} },
				flameweapon = { master = { [w_flame] = { state = ws_flame } }, slave = {} },
				launcher = { master = { [w_eat17] = { state = ws_eat17 }, [w_rr] = { state = ws_rr } }, slave = {} },
				beamweapon = { master = { [w_laser] = { state = ws_laser } }, slave = {} },
				status = {
					master = {
						[ce_small_local] = { state = {} }, [ce_behind] = { state = {} }, [ce_far] = { state = {} },
						[ce_heavy_flag] = { state = {} }, [ce_heavy_name] = { state = {} }, [ce_heavy_hp] = { state = {} }, [ce_dead] = { state = {} },
					},
					slave = { [ce_small_remote] = { state = {} } },
				},
				enemy = {
					master = {},
					slave = {
						[ce_small_local] = { state = { settings = ce_small_local._settings }, settings = ce_small_local._settings },
						[ce_small_remote] = { state = { settings = ce_small_remote._settings }, settings = ce_small_remote._settings },
						[ce_behind] = { state = { settings = ce_behind._settings }, settings = ce_behind._settings },
						[ce_far] = { state = { settings = ce_far._settings }, settings = ce_far._settings },
						[ce_heavy_flag] = { state = { settings = ce_heavy_flag._settings }, settings = ce_heavy_flag._settings },
						[ce_heavy_name] = { state = { settings = ce_heavy_name._settings }, settings = ce_heavy_name._settings },
						[ce_heavy_hp] = { state = { settings = ce_heavy_hp._settings }, settings = ce_heavy_hp._settings },
						[ce_dead] = { state = { settings = ce_dead._settings }, settings = ce_dead._settings },
					},
				},
				shield_dummy = { master = {}, slave = {} },
			},
			get_slave_entities = function(self, name)
				if name == "shield" then return {} end
				local grp = self.component_name_to_contexts[name]
				return grp and grp.slave or {}
			end,
		},
	}
	cur_state = c_state
	cur_state_name = "game"

	Unit.world_position = function(u) return mkv(u.x or 0, u.y or 0, u.z or 0) end
	Unit.world_rotation = function(u) return u._rot or { fx = 0, fy = 1, fz = 0 } end
	Unit.set_local_rotation = function(u, idx, q) u._rot = q end
	Unit.is_a = function(u, name) return type(u) == "table" and u._is_a == name end
	Unit.mover_fits_at = function() return true end
	Unit.animation_set_variable = function(u, var, val) LAST_ANIM_VAR = val end

	EntityAux.owner = function(u) return type(u) == "table" and u._peer or nil end
	EntityAux.has_component = function(u, c) return type(u) == "table" and u._comps and u._comps[c] == true end
	EntityAux.has_component_master = function(u, c)
		local grp = cur_state and cur_state.entity_manager.component_name_to_contexts[c]
		return grp ~= nil and grp.master[u] ~= nil
	end
	EntityAux.state = function(u, c)
		local grp = cur_state and cur_state.entity_manager.component_name_to_contexts[c]
		return grp and grp.slave[u] and grp.slave[u].state or nil
	end
	EntityAux.state_master = function(u, c)
		local grp = cur_state and cur_state.entity_manager.component_name_to_contexts[c]
		return grp and grp.master[u] and grp.master[u].state or nil
	end
	EntityAux.state_interface = function(u, iface)
		if iface == "weapon" then
			return EntityAux.state_master(u, "firearm") or EntityAux.state_master(u, "flameweapon")
				or EntityAux.state_master(u, "launcher") or EntityAux.state_master(u, "beamweapon")
		end
		return nil
	end
	EntityAux.queue_command = function(u, comp, cmd, arg)
		C_LOG[#C_LOG + 1] = { side = "any", u = u, comp = comp, cmd = cmd, arg = arg }
	end
	EntityAux.queue_command_master = function(u, comp, cmd, arg)
		C_LOG[#C_LOG + 1] = { side = "master", u = u, comp = comp, cmd = cmd, arg = arg }
		if comp == "mover" then
			local ms = EntityAux.state_master(u, "mover")
			if ms then
				if cmd == "acceleration" then ms.acceleration = arg
				elseif cmd == "deceleration" then ms.deceleration = arg
				elseif cmd == "deceleration_sideward" then ms.deceleration_sideward = arg
				elseif cmd == "constant_movement" then ms.constant_movement = arg
				end
			end
		elseif comp == "inventory" and cmd == "jumped" then
			local inv = EntityAux.state_master(u, "inventory")
			if inv and inv.backpack then
				EntityAux.queue_command_master(inv.backpack, "ammo_backpack", "backpack_used", arg)
			end
		elseif comp == "ammo_backpack" then
			local bs = EntityAux.state_master(u, "ammo_backpack")
			if bs then
				if cmd == "backpack_used" and (bs.num_uses or 0) > 0 then
					bs.float_num_uses = bs.float_num_uses - (arg or 1) * (bs.backpack_info.uses_per_unit or 1)
					bs.num_uses = math.max(0, math.round(bs.float_num_uses))
				elseif cmd == "set_uses" then
					bs.num_uses = arg
					bs.float_num_uses = arg
				end
			end
		elseif comp == "firearm" or comp == "flameweapon" or comp == "launcher" then
			local ws = EntityAux.state_master(u, comp)
			if ws and cmd == "set_ammo" and type(arg) == "table" then
				if arg.num_rounds ~= nil then ws.rounds = arg.num_rounds end
				if arg.num_mags ~= nil then ws.num_mags = arg.num_mags end
				if comp == "firearm" then ws.infinite_mags = arg.infinite_mags end
			end
		elseif comp == "beamweapon" then
			local ws = EntityAux.state_master(u, "beamweapon")
			if ws and cmd == "set_ammo" and type(arg) == "table" then
				-- 原版 BeamweaponComponent L420：如果传了 num_rounds 会直接覆盖 heat！
				if arg.num_rounds ~= nil then ws.heat = math.clamp(arg.num_rounds, 0, 1) end
				if arg.num_mags ~= nil then ws.num_mags = arg.num_mags end
			end
		end
	end
	EntityAux.queue_command_slave = function(u, comp, cmd, arg)
		C_LOG[#C_LOG + 1] = { side = "slave", u = u, comp = comp, cmd = cmd, arg = arg }
	end
	EntityAux.command_master_immediately = function(u, comp, cmd, arg)
		C_LOG[#C_LOG + 1] = { side = "imm", u = u, comp = comp, cmd = cmd, arg = arg }
	end

	local function c_count(u, comp, cmd)
		local n = 0
		for i = 1, #C_LOG do
			local e = C_LOG[i]
			if (u == nil or e.u == u) and e.comp == comp and e.cmd == cmd then n = n + 1 end
		end
		return n
	end
	local function c_last(u, comp, cmd)
		for i = #C_LOG, 1, -1 do
			local e = C_LOG[i]
			if (u == nil or e.u == u) and e.comp == comp and e.cmd == cmd then return e end
		end
		return nil
	end

	-- 构造新鲜类表测试延迟补装 + 全功能
	CharacterComponent = {
		entity_manager = c_state.entity_manager,
		can_jump = function(self, u) return CAN_JUMP_RET end,
		update_masters = function(self, entities, dt)
			if THROW_CC_UM then error("cc_um_boom") end
			for u, ctx in pairs(entities) do
				local st = ctx.state
				local ci = ctx.settings and ctx.settings.character_info
				if ci then
					LAST_CC_SEEN_STAM = ci.sprint_stamina
					LAST_CC_SEEN_REC = ci.dive_recovery_duration
				end
				-- 模拟原版 CharacterComponent L405：在 update_masters 内调 CharacterSubstateMachine.update
				if st and st._run_substate_in_um then
					CharacterSubstateMachine.update(u, ctx, dt, self)
				end
				-- 模拟原版 CharacterComponent L617-619：非冲刺非近战时回体力 +dt
				if st and type(st.sprint_stamina) == "number" and ci then
					if st.current_substate ~= CharacterSubstateSprint and st.current_state ~= CharacterStateMelee then
						st.sprint_stamina = math.min(ci.sprint_stamina, st.sprint_stamina + (dt or 0))
					end
				end
			end
		end,
		handle_animation_updates = function(self, u, ctx, dt)
			local ci = ctx.settings.character_info
			local mv = ctx.state.mover_state
			local spd = math.sqrt((mv.velocity.x or 0) ^ 2 + (mv.velocity.y or 0) ^ 2)
			local sp = math.min(spd, ci.move_speed_sprint_max)
			Unit.animation_set_variable(u, "move_speed", sp)
		end,
		handle_health_status_change = function() return false end,
		queue_command_master = function(self, u, comp, cmd, arg) EntityAux.queue_command_master(u, comp, cmd, arg) end,
	}

	CharacterStateMachine = {
		change_state = function(u, ctx, ns)
			if ns == ctx.state.current_state then return end
			ctx.state.new_state = ns
		end,
		animation_event = function() end,
	}
	CharacterSubstateMachine = {
		change_state = function(u, ctx, ns)
			if ns == ctx.state.current_substate then return end
			ctx.state.new_substate = ns
		end,
		update = function(u, ctx, dt, comp) end,
	}

	local DODGE_EXIT_N, DODGE_ENTER_N = 0, 0
	CharacterStateDodge = {
		name = "CharacterStateDodge",
		on_enter = function(u, ctx)
			DODGE_ENTER_N = DODGE_ENTER_N + 1
			ctx.state.dive_timer = 0
			ctx.state.dive_get_up = false
			ctx.state.wanted_move_speed = 10
		end,
		update = function(u, ctx, dt, comp) end,
		on_exit = function(u, ctx, next_s)
			DODGE_EXIT_N = DODGE_EXIT_N + 1
		end,
	}
	CharacterStateCrawl = {
		name = "CharacterStateCrawl",
		update = function(u, ctx, dt, comp) end,
	}

	InventoryComponent = {
		command_master = function(self, u, ctx, cmd, data)
			if THROW_INV_CM then error("inv_cm_boom") end
			LAST_INV_CM_DUR = ctx.settings.inventory_info.switch_weapon_duration
			return "cm_ok"
		end,
		update_masters = function(self, entities, dt)
			if THROW_INV_UM then error("inv_um_boom") end
			for u, ctx in pairs(entities) do
				if ctx.settings and ctx.settings.inventory_info then
					LAST_INV_UM_DUR = ctx.settings.inventory_info.switch_weapon_duration
				end
			end
			return "um_ok"
		end,
	}

	CharacterStateInteract = {
		name = "CharacterStateInteract",
		on_enter = function(u, ctx, prev_s, params)
			ctx.state.interact_time = params and params.t or 2.0
			ctx.state.interact_done = false
		end,
		update = function(u, ctx, dt, comp)
			if ctx.state.interact_time < 0 and ctx.state._chain_next_t then
				ctx.state.interact_time = ctx.state._chain_next_t
				ctx.state._chain_next_t = nil
				ctx.state.interact_done = false
			end
		end,
	}

	-- JumpFix 所需桩（并真加载 mod/src/hellbox_jump_fix.lua！）
	World = { physics_world = function() return {} end }
	WorldManager.get_world_proxy = function() return { get_world = function() return {} end } end
	CameraManager = {
		world_to_viewport = function(self, pos) return { x = 500, y = 400, z = 10 } end,
		screen_resolution = { width = 1280, height = 720 },
	}
	PhysicsWorld.make_raycast = function(pw, cb)
		return {
			cast = function(self, from, dir, dist)
				if dir.z and dir.z < -0.5 then
					-- target_cb：地面命中
					cb(true, mkv(from.x, from.y, 0), 50, mkv(0, 0, 1), {})
				else
					-- dist_cb：无阻挡，直达最大距离
					LAST_JUMP_RAY_DIST = dist
					cb(false, nil, nil)
				end
			end,
		}
	end

	CharacterStateJump = {
		name = "CharacterStateJump",
		on_enter = function() end,
		update = function() end,
		on_exit = function() end,
	}
	dofile("mod/src/hellbox_jump_fix.lua")

	-- 触发总线与控件延迟补装（跑 2 帧）
	CustomModifiersMod.apply_mods("reset")
	WorldManager:update(0.016)
	WorldManager:update(0.016)

	check(CharacterSubstateMachine._hb_ctl_act_cssm_upd == true, "Part C installed CharacterSubstateMachine.update hook")
	check(CharacterStateMachine._hb_ctl_act_csm == true, "Part C installed CharacterStateMachine.change_state (no_dive) hook")
	check(CharacterStateDodge._hb_ctl_act_dodge_upd == true and CharacterStateDodge._hb_ctl_act_dodge_enter == true, "Part C installed Dodge hooks")
	check(CharacterStateCrawl._hb_ctl_act_crawl_upd == true, "Part C installed Crawl hook")
	check(CharacterStateJump._hb_jump_fix == true and CharacterStateJump._hb_ctl_act_jump == true, "Part C + JumpFix both installed on CharacterStateJump")
	check(InventoryComponent._hb_ctl_act_inv_cm == true and InventoryComponent._hb_ctl_act_inv_um == true, "Part C installed InventoryComponent hooks")
	check(CharacterStateInteract._hb_ctl_act_interact == true, "Part C installed CharacterStateInteract hooks")

	-- ------------------------------------------------------------------------
	-- 测试 18：K04 E017 冲刺体力上限 / 回复倍率 / 无限体力 / 极速 / 耗尽自动断冲刺
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k04_sprint_stamina=10.0;k04_stamina_regen=3.0;k04_sprint_speed=1.50")
	c_cs1.current_state = CharacterStateIdle; c_cs1.current_substate = CharacterSubstateIdle
	c_cs1.sprint_stamina = 4.0
	local ctx_c1 = { state = c_cs1, settings = { character_info = c_ci } }
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.5)
	check(approx(LAST_CC_SEEN_STAM, 10.0) and approx(c_ci.sprint_stamina, 5.0),
		"E017 temporarily overrides character_info.sprint_stamina=10 and restores 5.0")
	check(approx(c_cs1.sprint_stamina, 5.5),
		"E017 regen 3.0x restores 4.0 + 0.5(vanilla) + 1.0(extra) = 5.5 in 0.5s")
	-- 抛错时共享表也必还原
	THROW_CC_UM = true
	local ok_cc_err = pcall(CharacterComponent.update_masters, CharacterComponent, { [cp1] = ctx_c1 }, 0.5)
	THROW_CC_UM = false
	check(not ok_cc_err and approx(c_ci.sprint_stamina, 5.0), "E017 restores sprint_stamina=5.0 even when update_masters throws")
	-- 冲刺中与近战中绝不回体力
	c_cs1.current_substate = CharacterSubstateSprint; c_cs1.sprint_stamina = 3.0
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.5)
	check(approx(c_cs1.sprint_stamina, 3.0), "E017 regen does NOT add stamina while sprinting")
	c_cs1.current_substate = CharacterSubstateIdle; c_cs1.current_state = CharacterStateMelee; c_cs1.sprint_stamina = 3.0
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.5)
	check(approx(c_cs1.sprint_stamina, 3.0), "E017 regen does NOT add stamina while meleeing")
	-- 回复 < 1.0x（0.5x）：减半回复且满条绝不倒扣
	c_cs1.current_state = CharacterStateIdle; c_cs1.current_substate = CharacterSubstateIdle
	CustomModifiersMod.apply_mods("k04_sprint_stamina=5.0;k04_stamina_regen=0.50")
	c_cs1.sprint_stamina = 5.0; c_cs1._hb_ctl_stam_last = 5.0
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 1.0)
	check(approx(c_cs1.sprint_stamina, 5.0), "E017 regen 0.5x never drains full stamina bar")
	c_cs1.sprint_stamina = 2.0; c_cs1._hb_ctl_stam_last = 2.0
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 1.0)
	check(approx(c_cs1.sprint_stamina, 2.5), "E017 regen 0.5x halves +1.0 vanilla gain to +0.5 (2.0 -> 2.5)")
	-- 降低上限到 2.0 -> 现值从 2.5 钳到 2.0
	CustomModifiersMod.apply_mods("k04_sprint_stamina=2.0")
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(approx(c_cs1.sprint_stamina, 2.0), "E017 clamps current stamina down to lowered max 2.0")
	-- 无限体力填满且不破坏原版 infinite_stamina（天赋标志）
	CustomModifiersMod.apply_mods("k04_inf_stamina_on=1;k04_sprint_stamina=5.0")
	c_cs1.infinite_stamina = false; c_cs1.sprint_stamina = 0.5
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(approx(c_cs1.sprint_stamina, 5.0) and c_cs1.infinite_stamina == false,
		"E017 k04_inf_stamina_on refills to 5.0 without clobbering perk infinite_stamina")
	-- 冲刺极速：仅冲刺子态乘 1.5x，走速不变，动画速度仍用原版 7.0 钳制
	CustomModifiersMod.apply_mods("k04_sprint_speed=1.50")
	c_cs1.current_substate = CharacterSubstateJog
	check(approx(B.speed_mult(c_state, cp1), 1.0), "E017 k04_sprint_speed does not boost jog")
	c_cs1.current_substate = CharacterSubstateSprint
	check(approx(B.speed_mult(c_state, cp1), 1.50), "E017 k04_sprint_speed boosts sprint via speed bus to 1.50x")
	c_ms1.velocity = { x = 10.5, y = 0, z = 0 }
	CharacterComponent:handle_animation_updates(cp1, ctx_c1, 0.016)
	check(approx(LAST_ANIM_VAR, 7.0), "E017 keeps vanilla move_speed_sprint_max=7.0 animation clamp intact")
	c_ms1.velocity = { x = 0, y = 0, z = 0 }
	-- 耗尽自动断冲刺：<=0.01 置 sprint_state="done" 且锁住喘气重进，恢复 >=0.5 解锁；有天赋 infinite_stamina 不误断
	CustomModifiersMod.apply_mods("k04_exhaust_stop_on=1")
	c_cs1.current_state = CharacterStateSprint; c_cs1.current_substate = CharacterSubstateSprint
	c_cs1.sprint_state = "sprint"; c_cs1.sprint_stamina = 0.01; c_cs1.infinite_stamina = false
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(c_cs1.sprint_state == "done" and c_cs1._hb_ctl_exhausted == true and C.should_block_sprint(c_state, cp1) == true,
		"E017 exhaust_stop exits sprint via sprint_state='done' and blocks re-entry")
	c_cs1.current_state = CharacterStateIdle; c_cs1.current_substate = CharacterSubstateIdle
	c_cs1.sprint_stamina = 0.2
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.1) -- 0.3 < 0.5
	check(C.should_block_sprint(c_state, cp1) == true, "E017 exhaust hysteresis keeps blocking below 0.5s stamina")
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.3) -- 0.6 >= 0.5
	check(c_cs1._hb_ctl_exhausted == nil and C.should_block_sprint(c_state, cp1) == false,
		"E017 exhaust unlocks sprint once stamina recovers >= 0.5s")
	c_cs1.infinite_stamina = true; c_cs1.current_substate = CharacterSubstateSprint; c_cs1.sprint_state = "sprint"; c_cs1.sprint_stamina = 0.01
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(c_cs1.sprint_state == "sprint", "E017 exhaust_stop does not interrupt perk_cardio infinite_stamina")
	c_cs1.infinite_stamina = false; c_cs1.current_substate = CharacterSubstateIdle; c_cs1.sprint_stamina = 5.0
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 19：K04 E018 加减速惯性（缩放 / 记原值 / 外部改写 / 坐车与载具豁免 / 关掉与门禁放回）
	-- ------------------------------------------------------------------------
	c_ms1.acceleration = 100; c_ms1.deceleration = 100; c_ms1.deceleration_sideward = nil
	c_ms_veh.acceleration = 30; c_ms_veh.deceleration = 40; c_ms_veh.deceleration_sideward = 20
	CustomModifiersMod.apply_mods("k04_inertia=0.10")
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 10) and approx(c_ms1.deceleration, 10) and c_ms1.deceleration_sideward == nil,
		"E018 scales player acceleration/deceleration to 10/10 and keeps nil sideward")
	check(approx(c_ms_veh.acceleration, 30) and approx(c_ms_veh.deceleration, 40) and approx(c_ms_veh.deceleration_sideward, 20),
		"E018 never touches vehicle mover")
	-- 外部改写检测：若外部将 acc 改为 200、sideward 改为 50 -> 记为新原值并按 0.10 缩成 20/5
	c_ms1.acceleration = 200; c_ms1.deceleration_sideward = 50
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 20) and approx(c_ms1.deceleration_sideward, 5),
		"E018 detects external overwrite as new orig and scales to 20 / 5")
	-- 关掉（1.0）-> 还原到新原值 200 / 100 / 50
	CustomModifiersMod.apply_mods("k04_inertia=1.0")
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 200) and approx(c_ms1.deceleration, 100) and approx(c_ms1.deceleration_sideward, 50),
		"E018 off restores latest orig values (200/100/50)")
	c_ms1.acceleration = 100; c_ms1.deceleration = 100; c_ms1.deceleration_sideward = nil
	-- 坐车时不改；play_blocked 还原
	CustomModifiersMod.apply_mods("k04_inertia=0.20")
	c_cs1.is_seated = true
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 100), "E018 skips seated player")
	c_cs1.is_seated = false
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 20), "E018 applies 20 when exited vehicle")
	PLAY_BLOCKED = true
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 100) and approx(c_ms1.deceleration, 100), "E018 restores 100/100 on play_blocked")
	PLAY_BLOCKED = false
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 20：K04 E019 永不停步与最低强制移速（每帧重申 / 特殊状态自动暂停 / 不破坏鱼跃冲刺 / 滑行比例）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k04_never_stop_on=1;k04_never_stop_min=0.70")
	c_cs1.current_state = CharacterStateIdle; c_cs1.current_substate = CharacterSubstateIdle
	c_cs1.input.movement = { x = 0, y = 0, z = 0 }; c_ms1.constant_movement = false
	WorldManager:update(0.016)
	check(c_ms1.constant_movement == true, "E019 sets mover constant_movement=true in Idle")
	check(approx(B.speed_mult(c_state, cp1), 0.70), "E019 k04_never_stop_min scales Idle coasting speed to 0.70")
	-- 按住移动输入或进入 Walk 时恢复 1.0
	c_cs1.input.movement = { x = 1, y = 0, z = 0 }
	check(approx(B.speed_mult(c_state, cp1), 1.0), "E019 k04_never_stop_min returns 1.0 when move input active")
	c_cs1.input.movement = { x = 0, y = 0, z = 0 }
	-- 原版冲刺/鱼跃退出把 constant_movement 清成 false 后，下一帧 update_masters 立刻重申为 true
	c_ms1.constant_movement = false
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(c_ms1.constant_movement == true, "E019 reasserts constant_movement=true right after sprint/dodge exit")
	-- 暂停状态（Interact / Stratagems / Map / Carry / Seated / Dead / Crawl）自动清回 false
	for _, pst in ipairs({ CharacterStateInteract, CharacterStateInteractObjective, CharacterStateStratagems, CharacterStateMap, CharacterStateCarry, CharacterStateSeated, CharacterStateDead, CharacterStateCrawl }) do
		c_cs1.current_state = CharacterStateIdle
		WorldManager:update(0.016)
		c_cs1.current_state = pst
		WorldManager:update(0.016)
		check(c_ms1.constant_movement == false, "E019 pauses and clears constant_movement in " .. pst.name)
	end
	-- 进入鱼跃时暂停管辖，但不破坏鱼跃原版自己的 constant_movement=true
	c_cs1.current_state = CharacterStateIdle
	WorldManager:update(0.016)
	c_cs1.current_state = CharacterStateDodge; c_ms1.constant_movement = true
	WorldManager:update(0.016)
	check(c_ms1.constant_movement == true and c_ms1._hb_ctl_const_move_owned == nil,
		"E019 yields constant_movement ownership to vanilla CharacterStateDodge without turning it off")
	-- 回到 Idle 恢复，关掉开关清回 false
	c_cs1.current_state = CharacterStateIdle
	WorldManager:update(0.016)
	check(c_ms1.constant_movement == true, "E019 resumes after returning to Idle")
	CustomModifiersMod.apply_mods("k04_never_stop_on=0")
	WorldManager:update(0.016)
	check(c_ms1.constant_movement == false, "E019 off cleanly resets constant_movement=false")
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 21：K04 E020 冲刺野蛮冲撞（前方小怪眩晕 / 本机直加与远端 RPC / 1.2s 冷却 / 豁免背后、远距、重甲、死怪、队友、从端玩家）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k04_ram_on=1")
	SIM_TIME = 500.0
	C._ram_cd = {}
	c_cs1.current_state = CharacterStateSprint; c_cs1.current_substate = CharacterSubstateSprint
	local loc_s0 = c_count(ce_small_local, "status", "add_status")
	local rpc_n0 = #RPC_LOG
	WorldManager:update(0.016)
	check(c_count(ce_small_local, "status", "add_status") == loc_s0 + 1, "E020 stuns local front small enemy via queue_command_master")
	local last_ram = c_last(ce_small_local, "status", "add_status")
	check(type(last_ram.arg) == "table" and last_ram.arg.status_effect == "flashbang_stun", "E020 uses vanilla flashbang_stun template")
	check(#RPC_LOG == rpc_n0 + 1 and RPC_LOG[#RPC_LOG].peer == "peer_host" and RPC_LOG[#RPC_LOG].rpc == "rpc_add_status_request"
		and RPC_LOG[#RPC_LOG].target == ce_small_remote and RPC_LOG[#RPC_LOG].tpl == "flashbang_stun",
		"E020 stuns remote-owned small enemy via vanilla rpc_add_status_request")
	-- 背后 / 远距 / 重甲(heavy标记、名称、高血) / 死怪 / 潜兵 全部豁免
	check(c_count(ce_behind, "status", "add_status") == 0, "E020 skips enemy behind sprinter")
	check(c_count(ce_far, "status", "add_status") == 0, "E020 skips enemy out of reach")
	check(c_count(ce_heavy_flag, "status", "add_status") == 0, "E020 skips heavy-flagged enemy")
	check(c_count(ce_heavy_name, "status", "add_status") == 0, "E020 skips heavy-named enemy (cyborg_hulk)")
	check(c_count(ce_heavy_hp, "status", "add_status") == 0, "E020 skips high-HP heavy enemy (>=800)")
	check(c_count(ce_dead, "status", "add_status") == 0, "E020 skips dead enemy")
	check(c_count(cp_remote, "status", "add_status") == 0, "E020 skips teammates")
	-- 1.2s 冷却期内不连晕；超过 1.2s 后再次眩晕
	SIM_TIME = 500.6
	WorldManager:update(0.016)
	check(c_count(ce_small_local, "status", "add_status") == loc_s0 + 1 and #RPC_LOG == rpc_n0 + 1,
		"E020 respects 1.2s per-enemy cooldown")
	SIM_TIME = 501.3
	WorldManager:update(0.016)
	check(c_count(ce_small_local, "status", "add_status") == loc_s0 + 2 and #RPC_LOG == rpc_n0 + 2,
		"E020 stuns again after 1.2s cooldown expires")
	-- 非冲刺状态不触发
	c_cs1.current_state = CharacterStateWalk; c_cs1.current_substate = CharacterSubstateJog
	SIM_TIME = 505.0
	WorldManager:update(0.016)
	check(c_count(ce_small_local, "status", "add_status") == loc_s0 + 2, "E020 does not trigger outside sprint")
	-- 回归：模拟 hellbox_controls_enemy.lua 覆盖 C.is_heavy_enemy 后，k04_ram_on 冲刺绝不能把 StateGame 传进 LuaSettingsManager（防 C++ Unit.get_data 闪退）
	do
		local saved_lsm_get = LuaSettingsManager.get_settings_by_unit
		local bad_lsm_arg = nil
		LuaSettingsManager.get_settings_by_unit = function(self, u)
			if u == c_state or (type(u) == "table" and u.entity_manager ~= nil) or not Unit.alive(u) then
				bad_lsm_arg = u
				error("C++ CTD simulation: non-unit or dead unit passed to Unit.get_data")
			end
			return saved_lsm_get(self, u)
		end
		local saved_heavy = C.is_heavy_enemy
		local orig_cm_heavy = CustomModifiersMod.is_heavy_enemy
		CustomModifiersMod.is_heavy_enemy = function(u)
			if not u or not C.unit_alive(u) then return false end
			local s = LuaSettingsManager:get_settings_by_unit(u)
			if type(s) == "table" and s.heavy == true then return true end
			return false
		end
		-- 复现 hellbox_controls_enemy.lua 覆盖后的新签名行为（兼容单参/双参且前置 unit_alive）
		C.is_heavy_enemy = function(a1, a2)
			local u = (a2 ~= nil) and a2 or a1
			if not u or not C.unit_alive(u) then return false end
			local ok, yes = pcall(CustomModifiersMod.is_heavy_enemy, u)
			return ok and yes == true
		end
		c_cs1.current_state = CharacterStateSprint; c_cs1.current_substate = CharacterSubstateSprint
		C._ram_cd = {}
		SIM_TIME = 508.0
		local loc_before = c_count(ce_small_local, "status", "add_status")
		WorldManager:update(0.016)
		check(bad_lsm_arg == nil and c_count(ce_small_local, "status", "add_status") == loc_before + 1
			and c_count(ce_heavy_flag, "status", "add_status") == 0
			and C.is_heavy_enemy(c_state, ce_heavy_flag) == true
			and C.is_heavy_enemy(c_state) == false,
			"E020 regression: k04_ram never passes StateGame to LuaSettingsManager even when C.is_heavy_enemy is overwritten by controls_enemy")
		C.is_heavy_enemy = saved_heavy
		CustomModifiersMod.is_heavy_enemy = orig_cm_heavy
		LuaSettingsManager.get_settings_by_unit = saved_lsm_get
	end
	c_cs1.current_state = CharacterStateIdle; c_cs1.current_substate = CharacterSubstateIdle
	CustomModifiersMod.apply_mods("reset")
	-- ------------------------------------------------------------------------
	-- 测试 22：K04 E021 匍匐速度 / 匍匐转身（区分普通匍匐与倒地爬行 / 不改共享表）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k04_crawl_speed=3.0;k04_crawl_turn=5.0")
	c_cs1.current_state = CharacterStateCrawl; c_cs1.forced_rotation_speed = nil
	check(approx(B.speed_mult(c_state, cp1), 3.0), "E021 k04_crawl_speed=3.0 applies in CharacterStateCrawl")
	CharacterSubstateMachine.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(approx(c_cs1.forced_rotation_speed, math.pow(0.2, 5.0)) and approx(c_ci.rotation_speed_crawl, 0.2),
		"E021 k04_crawl_turn sets forced_rotation_speed = 0.2^5 without mutating character_info")
	-- 已有 forced_rotation_speed 时不覆盖
	c_cs1.forced_rotation_speed = 0.77
	CharacterSubstateMachine.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(approx(c_cs1.forced_rotation_speed, 0.77), "E021 respects existing non-nil forced_rotation_speed")
	-- 倒地爬行完全不受 E021 速度与转身影响
	c_cs1.current_state = CharacterStateDownedCrawl; c_cs1.forced_rotation_speed = nil
	check(approx(B.speed_mult(c_state, cp1), 1.0), "E021 crawl speed does NOT affect CharacterStateDownedCrawl")
	CharacterSubstateMachine.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(c_cs1.forced_rotation_speed == nil, "E021 crawl turn does NOT affect CharacterStateDownedCrawl")
	-- 超过总线 3.0 上限（如 4.0）平稳钳到 3.0
	CustomModifiersMod.apply_mods("k04_crawl_speed=4.0")
	c_cs1.current_state = CharacterStateCrawl
	check(approx(B.speed_mult(c_state, cp1), 3.0), "E021 crawl speed 4.0 clamps at bus upper limit 3.0")
	c_cs1.current_state = CharacterStateIdle
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 23：K04 E022 换弹移速 / 开火移速（含 0% 真正站定与禁偷跑冲刺）/ 换弹转身叠加 K01 与武器系数
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k01_move=1.50;k04_reload_speed=0.0;k04_fire_speed=0.0;k04_reload_turn=0.25;k01_turn=0.50")
	c_cs1.current_state = CharacterStateReload; c_cs1.current_substate = CharacterSubstateIdle; c_cs1.forced_rotation_speed = nil
	check(B.speed_mult(c_state, cp1) == 0.0, "E022 k04_reload_speed=0 outputs exact 0.0 even with k01_move=1.50")
	check(C.should_block_sprint(c_state, cp1) == true, "E022 0% stand reload blocks entering sprint")
	-- 正在冲刺时进站定换弹 -> cc_post 立即踢出冲刺
	c_cs1.current_substate = CharacterSubstateSprint; c_cs1.sprint_state = "sprint"
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(c_cs1.sprint_state == "done", "E022 0% stand reload kicks active sprinter out via sprint_state='done'")
	-- 换弹转身：端到端在 CharacterComponent:update_masters 内同时叠加 K01(k01_turn=0.5)、E017(sprint_stamina=10)、E023(dive_recovery=0.2) 与 E022(reload_turn=0.25)
	CustomModifiersMod.apply_mods("k01_move=1.50;k01_turn=0.50;k04_sprint_stamina=10.0;k04_reload_speed=0.0;k04_fire_speed=0.0;k04_reload_turn=0.25;k05_dive_recovery=0.20")
	c_cs1.current_substate = CharacterSubstateIdle; c_cs1.forced_rotation_speed = nil; c_cs1._run_substate_in_um = true
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	c_cs1._run_substate_in_um = nil
	local expected_r_k01 = math.pow(0.0005, 0.5)
	local expected_rt = 1.0 - (1.0 - expected_r_k01) * 0.8 * 0.25
	check(approx(c_cs1.forced_rotation_speed, expected_rt, 1e-4)
		and approx(LAST_CC_SEEN_STAM, 10.0) and approx(LAST_CC_SEEN_REC, 0.20)
		and approx(c_ci.rotation_speed, 0.0005) and approx(c_ci.sprint_stamina, 5.0) and approx(c_ci.dive_recovery_duration, 1.0),
		"E022 reload_turn end-to-end inside update_masters composes K01+E017+E023 and restores all shared character_info fields")
	-- 开火移速：4 个 Fire 状态 + Carry(开火) 均输出 0.0；Aim / Walk / Carry(不开火) 输出 1.50
	for _, fst in ipairs({ CharacterStateFire, CharacterStateWalkFire, CharacterStateAimFire, CharacterStateAimWalkFire }) do
		c_cs1.current_state = fst
		check(B.speed_mult(c_state, cp1) == 0.0, "E022 k04_fire_speed=0 outputs 0.0 in " .. fst.name)
	end
	c_cs1.current_state = CharacterStateCarry; c_cs1.carry_is_firing = true
	check(B.speed_mult(c_state, cp1) == 0.0, "E022 k04_fire_speed=0 outputs 0.0 in CharacterStateCarry while firing")
	c_cs1.carry_is_firing = false
	check(approx(B.speed_mult(c_state, cp1), 1.50), "E022 k04_fire_speed ignores Carry when not firing")
	c_cs1.current_state = CharacterStateAim
	check(approx(B.speed_mult(c_state, cp1), 1.50), "E022 k04_fire_speed ignores Aim (not firing)")
	c_cs1.current_state = CharacterStateIdle; c_cs1.forced_rotation_speed = nil
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 24：K05 E023 允许鱼跃（禁扑）/ 落地硬直 / 硬直期可立即再扑
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k05_dive_on=0")
	c_cs1.current_state = CharacterStateWalk; c_cs1.new_state = nil
	CharacterStateMachine.change_state(cp1, ctx_c1, CharacterStateDodge)
	check(c_cs1.new_state == nil, "E023 k05_dive_on=0 blocks entering CharacterStateDodge")
	CharacterStateMachine.change_state(cp1, ctx_c1, CharacterStateJump)
	check(c_cs1.new_state == CharacterStateJump, "E023 k05_dive_on=0 does NOT block jumppack (CharacterStateJump)")
	-- 从 CharacterStateTeleport 尝试切 CharacterStateDodge 时重定向回 Idle 防卡死
	c_cs1.current_state = CharacterStateTeleport; c_cs1.new_state = nil
	CharacterStateMachine.change_state(cp1, ctx_c1, CharacterStateDodge)
	check(c_cs1.new_state == CharacterStateIdle, "E023 k05_dive_on=0 redirects Teleport->Dodge to Idle safely")
	-- 落地硬直覆写 + 还原 + 抛错还原
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_recovery=0.05")
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(approx(LAST_CC_SEEN_REC, 0.05) and approx(c_ci.dive_recovery_duration, 1.0),
		"E023 overrides dive_recovery_duration=0.05 inside update_masters and restores 1.0")
	THROW_CC_UM = true
	pcall(CharacterComponent.update_masters, CharacterComponent, { [cp1] = ctx_c1 }, 0.016)
	THROW_CC_UM = false
	check(approx(c_ci.dive_recovery_duration, 1.0), "E023 restores dive_recovery_duration=1.0 on error")
	-- 硬直期可立即再扑：在 Dodge 恢复段（dive_get_up=true, dive_timer>0.8, input.dodge=true）重入 Dodge
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_chain_on=1")
	CAN_JUMP_RET = false
	DODGE_EXIT_N, DODGE_ENTER_N = 0, 0
	c_cs1.current_state = CharacterStateDodge; c_cs1.new_state = nil
	c_cs1.dive_timer = 1.0; c_cs1.dive_get_up = false; c_cs1.input.dodge = true -- 按住趴地不算起身硬直
	CharacterStateDodge.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(DODGE_ENTER_N == 0, "E023 chain_dive ignores prone holding (dive_get_up=false)")
	c_cs1.dive_get_up = true -- 松键起身硬直期再按鱼跃 -> 立即再扑
	CharacterStateDodge.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(DODGE_EXIT_N == 1 and DODGE_ENTER_N == 1 and c_cs1.dive_timer == 0 and c_cs1.dive_get_up == false,
		"E023 chain_dive cleanly exits and re-enters CharacterStateDodge in recovery phase")
	-- Crawl 起身恢复段按鱼跃 -> 走 CharacterStateMachine.change_state(Dodge)；若能跳包则切 Jump
	c_cs1.current_state = CharacterStateCrawl; c_cs1.new_state = nil
	c_cs1.dive_timer = 1.0; c_cs1.dive_get_up = true; c_cs1.input.dodge = true
	CharacterStateCrawl.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(c_cs1.new_state == CharacterStateDodge, "E023 chain_dive transitions Crawl recovery -> CharacterStateDodge")
	c_cs1.new_state = nil; CAN_JUMP_RET = true
	CharacterStateCrawl.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(c_cs1.new_state == CharacterStateJump, "E023 chain_dive respects can_jump -> CharacterStateJump")
	CAN_JUMP_RET = false; c_cs1.input.dodge = false; c_cs1.new_state = nil
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 25：K05 E024 鱼跃自动换弹 / 激光散热（实弹/喷火/发射器/一次性/协同背包/激光/跳过4类/远端从端）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_reload_on=1;k05_dive_reload_cost_on=1")
	-- 1) 实弹不满弹匣 + 有备弹 -> 补满并扣 1 匣，发 reload_done
	c_cs1.current_weapon = w_rifle; c_inv1.current_weapon = w_rifle
	ws_rifle.rounds = 10; ws_rifle.num_mags = 3; ws_rifle.infinite_mags = false
	local rd0 = c_count(w_rifle, "firearm", "reload_done")
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rifle.rounds == 30 and ws_rifle.num_mags == 2 and ws_rifle.infinite_mags == false
		and c_count(w_rifle, "firearm", "reload_done") == rd0 + 1,
		"E024 refills firearm 10->30, deducts 1 mag 3->2, sends reload_done")
	-- 2) 满弹匣跳过，不浪费弹匣
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rifle.rounds == 30 and ws_rifle.num_mags == 2, "E024 skips already full firearm without wasting mag")
	-- 3) 0 备弹在 cost_on=1 时跳过，cost_on=0 时免费补满
	ws_rifle.rounds = 5; ws_rifle.num_mags = 0
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rifle.rounds == 5, "E024 skips empty-reserve firearm when cost_on=1")
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_reload_on=1;k05_dive_reload_cost_on=0")
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rifle.rounds == 30 and ws_rifle.num_mags == 0, "E024 refills firearm free when cost_on=0")
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_reload_on=1;k05_dive_reload_cost_on=1")
	-- 3b) infinite_mags=true 实弹武器：补满但不扣弹匣且保留 infinite_mags=true
	ws_rifle.rounds = 5; ws_rifle.num_mags = 1; ws_rifle.infinite_mags = true
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rifle.rounds == 30 and ws_rifle.num_mags == 1 and ws_rifle.infinite_mags == true,
		"E024 preserves infinite_mags=true without deducting mags")
	ws_rifle.infinite_mags = false
	-- 3c) 远端从端潜兵不触发本机自动换弹
	ws_rifle.rounds = 5; ws_rifle.num_mags = 2
	CharacterStateDodge.on_enter(cp_remote, { state = { current_weapon = w_rifle } })
	check(ws_rifle.rounds == 5, "E024 skips remote slave player")
	-- 4) 喷火器 + 一次性 EAT-17（跳过）+ 协同换弹无后坐力炮（扣背包）
	c_cs1.current_weapon = w_flame; ws_flame.rounds = 40; ws_flame.num_mags = 2
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_flame.rounds == 100 and ws_flame.num_mags == 1, "E024 refills flameweapon and deducts 1 mag")
	c_cs1.current_weapon = w_eat17; ws_eat17.rounds = 0
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_eat17.rounds == 0, "E024 skips disposable EAT-17 (magazines_max=0, num_mags=0)")
	c_cs1.current_weapon = w_rr; c_inv1.backpack = c_bp_rr; ws_rr.rounds = 0; c_bs_rr.num_uses = 3; c_bs_rr.float_num_uses = 3
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rr.rounds == 1 and c_bs_rr.num_uses == 2, "E024 assisted_reload refills launcher and consumes 1 backpack use")
	ws_rr.rounds = 0; c_bs_rr.num_uses = 0; c_bs_rr.float_num_uses = 0
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_rr.rounds == 0, "E024 assisted_reload skips when ammo_backpack has 0 uses")
	c_inv1.backpack = c_bp_jump
	-- 5) 激光武器：未过热清零 heat 且绝不发 num_rounds 给 set_ammo、不扣芯；过热在 cost_on=1 时扣 1 散热芯清热，无芯不清
	c_cs1.current_weapon = w_laser; ws_laser.heat = 0.65; ws_laser.overheated = false; ws_laser.num_mags = 2
	local bm0 = c_count(w_laser, "beamweapon", "set_ammo")
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_laser.heat == 0 and ws_laser.num_mags == 2 and c_count(w_laser, "beamweapon", "set_ammo") == bm0,
		"E024 cools non-overheated beamweapon directly to 0 without set_ammo or heatsink loss")
	ws_laser.heat = 1.0; ws_laser.overheated = true; ws_laser.num_mags = 2
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	local last_bm = c_last(w_laser, "beamweapon", "set_ammo")
	check(ws_laser.heat == 0 and ws_laser.overheated == false and ws_laser.num_mags == 1
		and last_bm and last_bm.arg.num_rounds == nil,
		"E024 overheated beamweapon deducts 1 heatsink via set_ammo({num_mags}) NEVER passing num_rounds")
	ws_laser.heat = 1.0; ws_laser.overheated = true; ws_laser.num_mags = 0
	CharacterStateDodge.on_enter(cp1, ctx_c1)
	check(ws_laser.heat == 1.0 and ws_laser.overheated == true, "E024 overheated beamweapon with 0 heatsinks skips when cost_on=1")
	-- 6) 显式跳过电弧/军刀/C4/治疗枪
	local c_log_before = #C_LOG
	for _, skip_w in ipairs({ w_arc, w_saber, w_c4, w_rep80 }) do
		c_cs1.current_weapon = skip_w
		CharacterStateDodge.on_enter(cp1, ctx_c1)
	end
	check(#C_LOG == c_log_before, "E024 skips arcweapon / meleeweapon / throwable_weapon / healbeam with 0 commands")
	c_cs1.current_weapon = w_rifle
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 26：K05 E025 鱼跃无敌帧（health+shield 均 0 / 严判 CharacterStateDodge 而非 is_dodging / 超时与禁扑放行）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_iframe=0.40")
	c_cs1.current_state = CharacterStateDodge; c_cs1.dive_timer = 0.25; c_hs1.is_dodging = true
	check(B.damage_mult(c_state, cp1, { power = 50 }, "health") == 0.0
		and B.damage_mult(c_state, cp1, { power = 50 }, "shield") == 0.0,
		"E025 returns 0.0 for both health and shield while dive_timer <= iframe")
	c_cs1.dive_timer = 0.45
	check(approx(B.damage_mult(c_state, cp1, { power = 50 }, "health"), 1.0),
		"E025 returns 1.0 once dive_timer > iframe")
	-- 趴地（CharacterStateCrawl 且 is_dodging=true）绝不能无敌！
	c_cs1.current_state = CharacterStateCrawl; c_cs1.dive_timer = 0.1; c_hs1.is_dodging = true
	check(approx(B.damage_mult(c_state, cp1, { power = 50 }, "health"), 1.0),
		"E025 NEVER grants invincibility in CharacterStateCrawl even with is_dodging=true")
	-- 远端从端潜兵无 character 主端状态 -> 退回 1.0（主端由其本机判 0）
	check(approx(B.damage_mult(c_state, cp_remote, { power = 50 }, "health"), 1.0),
		"E025 returns 1.0 for remote slave player lacking master character state")
	c_cs1.current_state = CharacterStateIdle; c_hs1.is_dodging = false
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 27：K05 E026 跳包最大距离 / 滞空 / 燃料补偿 / 二段跳 + 防互包死循环
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k05_jump_dist=24;k05_jump_air=1.50;k05_jump_charges=2")
	check(C.jump_max_dist() == 24 and approx(C.jump_air_time(), 2.1),
		"E026 jump_max_dist=24 and jump_air_time=2.1 (1.4*1.5)")
	-- 完整跑一次起跳->落地（第 1 跳）：验证射线 24m、滞空 2.1s、燃料按 12/24 补偿成 12.0、落地恢复满燃料 60
	c_bs_jump.num_uses = 60; c_bs_jump.float_num_uses = 60
	c_cs1._hb_ctl_jump_seq = nil; c_cs1._hb_ctl_jump_snap = nil
	CharacterStateJump.on_enter(cp1, ctx_c1, CharacterStateIdle, nil, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- ST_SHIELD -> ST_DIST
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- ST_DIST 发射线(24m) -> 回调置 jump_distance=24
	check(LAST_JUMP_RAY_DIST == 24 and c_cs1.jump_distance == 24, "E026 JumpFix casts distance ray at dynamic 24m")
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- ST_DIST -> ST_TARGET
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- ST_TARGET 发射线 -> 回调置 jump_target
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- ST_TARGET -> ST_AIR（发 jumped 并扣燃料）
	local last_jmp = c_last(cp1, "inventory", "jumped")
	check(c_cs1.jump_state == 4 and approx(c_cs1.jump_timer, 2.1) and last_jmp and approx(last_jmp.arg, 12.0),
		"E026 JumpFix sets air_time=2.1 and compensates fuel distance 24*(12/24)=12.0")
	check(approx(c_bs_jump.float_num_uses, 57.6) and c_bs_jump.num_uses == 58,
		"E026 takeoff deducts compensated fuel 60 -> 57.6 (num_uses=58)")
	CharacterStateJump.update(cp1, ctx_c1, 2.2, CharacterComponent) -- ST_AIR -> ST_LAND（第 1 跳落地恢复燃料！）
	check(c_cs1.jump_state == 5 and approx(c_bs_jump.float_num_uses, 60) and c_bs_jump.num_uses == 60 and c_cs1._hb_ctl_jump_seq == 1,
		"E026 Jump #1 landing restores pre-jump fuel 60 and increments jump_seq=1")
	CharacterStateJump.on_exit(cp1, ctx_c1)
	-- 第 2 跳：起跳扣燃料，落地不再恢复且清零 jump_seq
	CharacterStateJump.on_enter(cp1, ctx_c1, CharacterStateIdle, nil, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- 1->2
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- cast 24
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- 2->3
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- cast target
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent) -- 3->4
	CharacterStateJump.update(cp1, ctx_c1, 2.2, CharacterComponent) -- 4->5
	check(approx(c_bs_jump.float_num_uses, 57.6) and c_bs_jump.num_uses == 58 and c_cs1._hb_ctl_jump_seq == 0,
		"E026 Jump #2 landing keeps deducted fuel 57.6/58 and resets jump_seq=0")
	CharacterStateJump.on_exit(cp1, ctx_c1)
	-- 第 1 跳后若关回单跳（k05_jump_charges=1）或开 jump_inf，cc_post 自动清空 _hb_ctl_jump_seq
	c_cs1._hb_ctl_jump_seq = 1
	CustomModifiersMod.apply_mods("k05_jump_charges=1")
	CharacterComponent:update_masters({ [cp1] = ctx_c1 }, 0.016)
	check(c_cs1._hb_ctl_jump_seq == nil, "E026 switching back to k05_jump_charges=1 clears stale _hb_ctl_jump_seq")
	-- 短跳（8m）不做反向放大补偿
	CustomModifiersMod.apply_mods("k05_jump_dist=8;k05_jump_air=1.0;k05_jump_charges=1")
	CharacterStateJump.on_enter(cp1, ctx_c1, CharacterStateIdle, nil, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent)
	CharacterStateJump.update(cp1, ctx_c1, 0.016, CharacterComponent)
	local last_jmp8 = c_last(cp1, "inventory", "jumped")
	check(LAST_JUMP_RAY_DIST == 8 and last_jmp8 and approx(last_jmp8.arg, 8.0),
		"E026 short jump 8m sends raw 8.0 fuel distance without over-scaling")
	CharacterStateJump.on_exit(cp1, ctx_c1)
	-- 防互包死循环检验：连续跑 20 帧 WorldManager:update，CharacterStateJump.update 函数引用保持稳定！
	WorldManager:update(0.016)
	local stable_ju = CharacterStateJump.update
	local stayed_stable = true
	for _ = 1, 20 do
		WorldManager:update(0.016)
		if CharacterStateJump.update ~= stable_ju then stayed_stable = false end
	end
	check(stayed_stable, "E026 CharacterStateJump.update stays stable across 20 ticks (no re-wrap ping-pong with custom_modifiers)")
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 28：K05 E027 切枪耗时倍率（收枪 command_master + 掏枪 update_masters 双入口 / 下限 0.02s / 抛错还原）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k05_switch_speed=0.25")
	c_inv_info.switch_weapon_duration = 0.5
	local inv_ctx = { state = c_inv1, settings = { inventory_info = c_inv_info } }
	local r_cm = InventoryComponent:command_master(cp1, inv_ctx, "switch_weapon", 1)
	check(r_cm == "cm_ok" and approx(LAST_INV_CM_DUR, 0.125) and approx(c_inv_info.switch_weapon_duration, 0.5),
		"E027 command_master sees 0.125s and restores shared switch_weapon_duration=0.5")
	local r_um = InventoryComponent:update_masters({ [cp1] = inv_ctx }, 0.016)
	check(r_um == "um_ok" and approx(LAST_INV_UM_DUR, 0.125) and approx(c_inv_info.switch_weapon_duration, 0.5),
		"E027 update_masters sees 0.125s and restores shared switch_weapon_duration=0.5")
	-- 抛错必还原
	THROW_INV_CM = true; pcall(InventoryComponent.command_master, InventoryComponent, cp1, inv_ctx, "switch_weapon", 1); THROW_INV_CM = false
	THROW_INV_UM = true; pcall(InventoryComponent.update_masters, InventoryComponent, { [cp1] = inv_ctx }, 0.016); THROW_INV_UM = false
	check(approx(c_inv_info.switch_weapon_duration, 0.5), "E027 restores switch_weapon_duration=0.5 even when both hooks throw")
	-- 硬下限 0.02s
	CustomModifiersMod.apply_mods("k05_switch_speed=0.05")
	c_inv_info.switch_weapon_duration = 0.2 -- 0.2 * 0.05 = 0.01 -> 钳 0.02
	InventoryComponent:command_master(cp1, inv_ctx, "switch_weapon", 1)
	check(approx(LAST_INV_CM_DUR, 0.02) and approx(c_inv_info.switch_weapon_duration, 0.2),
		"E027 clamps switch_weapon_duration floor at 0.02s")
	c_inv_info.switch_weapon_duration = 0.5
	-- 非潜兵不改 + play_blocked 恢复
	LAST_INV_CM_DUR = nil
	InventoryComponent:command_master(ce_small_local, inv_ctx, "switch_weapon", 1)
	check(approx(LAST_INV_CM_DUR, 0.5), "E027 skips non-player units")
	PLAY_BLOCKED = true
	InventoryComponent:command_master(cp1, inv_ctx, "switch_weapon", 1)
	check(approx(LAST_INV_CM_DUR, 0.5), "E027 play_blocked returns vanilla 0.5s")
	PLAY_BLOCKED = false
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 29：K05 E028 读条交互耗时倍率（on_enter + 连按 update / 下限 0.08s / 0s 不碰 / 不放慢极短读条 / 跨局清理）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k05_interact_speed=0.50")
	CharacterStateInteract.on_enter(cp1, ctx_c1, CharacterStateIdle, { t = 2.0 })
	check(approx(c_cs1.interact_time, 1.0), "E028 scales 2.0s interact_time -> 1.0s at 0.50x")
	-- 0s 瞬时交互不动
	CharacterStateInteract.on_enter(cp1, ctx_c1, CharacterStateIdle, { t = 0 })
	check(c_cs1.interact_time == 0, "E028 leaves instant 0s interact untouched")
	-- 下限 0.08s（0.10 * 0.50 = 0.05 -> 0.08），且不把原本 <0.08s（0.05s）反向拉慢到 0.08s
	CharacterStateInteract.on_enter(cp1, ctx_c1, CharacterStateIdle, { t = 0.10 })
	check(approx(c_cs1.interact_time, 0.08), "E028 clamps scaled time at >= 0.08s floor")
	CharacterStateInteract.on_enter(cp1, ctx_c1, CharacterStateIdle, { t = 0.05 })
	check(approx(c_cs1.interact_time, 0.05), "E028 never slows sub-0.08s action when mult < 1")
	-- 连按续交互（update 中 pre_t < 0 -> 重赋 2.0s -> 缩至 1.0s）
	c_cs1.interact_time = -0.05; c_cs1._chain_next_t = 2.0
	CharacterStateInteract.update(cp1, ctx_c1, 0.016, CharacterComponent)
	check(approx(c_cs1.interact_time, 1.0), "E028 scales chained interact_time inside update")
	-- 变慢倍率 2.0x
	CustomModifiersMod.apply_mods("k05_interact_speed=2.00")
	CharacterStateInteract.on_enter(cp1, ctx_c1, CharacterStateIdle, { t = 2.0 })
	check(approx(c_cs1.interact_time, 4.0), "E028 scales 2.0s -> 4.0s at 2.00x")
	-- play_blocked 恢复原版
	PLAY_BLOCKED = true
	CharacterStateInteract.on_enter(cp1, ctx_c1, CharacterStateIdle, { t = 2.0 })
	check(approx(c_cs1.interact_time, 2.0), "E028 play_blocked returns vanilla 2.0s")
	PLAY_BLOCKED = false

	-- HellBoxAlive 关掉还原 E018/E019 + StateGame:on_exit 清 C._ram_cd
	CustomModifiersMod.apply_mods("k04_inertia=0.20;k04_never_stop_on=1")
	c_cs1.current_state = CharacterStateIdle
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 20) and c_ms1.constant_movement == true, "Part C active before HellBoxAlive off")
	HellBoxAlive._on = false
	WorldManager:update(0.016)
	check(approx(c_ms1.acceleration, 100) and c_ms1.constant_movement == false,
		"Part C HellBoxAlive off restores E018 inertia and E019 constant_movement")
	HellBoxAlive._on = true
	C._ram_cd[ce_small_local] = 999
	StateGame:on_exit()
	check(next(C._ram_cd) == nil, "StateGame.on_exit clears Part C C._ram_cd cache")
	CustomModifiersMod.apply_mods("reset")
end

-- ============================================================================
-- 部分 D：K06 近战格斗强化（E029 近战冲击波 / E030 太刀横扫 / E031 近战强控）
-- ============================================================================
do
	local D_TIME = 500.0
	local D_CAN_GET = nil -- nil=全部可用；table=白名单
	Application = {
		time_since_launch = function() return D_TIME end,
		can_get = function(kind, path)
			if kind ~= "particles" then return true end
			if D_CAN_GET == nil then return true end
			return D_CAN_GET[path] == true
		end,
	}

	local vec_mt
	vec_mt = {
		__add = function(a, b) return setmetatable({ x = (a.x or 0) + (b.x or 0), y = (a.y or 0) + (b.y or 0), z = (a.z or 0) + (b.z or 0) }, vec_mt) end,
		__sub = function(a, b) return setmetatable({ x = (a.x or 0) - (b.x or 0), y = (a.y or 0) - (b.y or 0), z = (a.z or 0) - (b.z or 0) }, vec_mt) end,
		__mul = function(a, s)
			if type(a) == "number" then a, s = s, a end
			return setmetatable({ x = (a.x or 0) * s, y = (a.y or 0) * s, z = (a.z or 0) * s }, vec_mt)
		end,
	}
	local function dv(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec_mt) end

	Vector3 = setmetatable({
		length = function(v) return math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2) end,
		normalize = function(v)
			local l = math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
			if l > 1e-6 then return dv((v.x or 0) / l, (v.y or 0) / l, (v.z or 0) / l) end
			return dv(0, 1, 0)
		end,
		dot = function(a, b) return (a.x or 0) * (b.x or 0) + (a.y or 0) * (b.y or 0) + (a.z or 0) * (b.z or 0) end,
		angle_z = function() return 0 end,
	}, { __call = function(_, x, y, z) return dv(x, y, z) end })

	Vector3Aux = {
		box = function(dst, v) dst.x, dst.y, dst.z = v.x or 0, v.y or 0, v.z or 0; return dst end,
		unbox = function(t) return dv(t.x or 0, t.y or 0, t.z or 0) end,
	}

	Quaternion = {
		forward = function(q) return dv((q and q.fx) or 0, (q and q.fy) or 1, (q and q.fz) or 0) end,
	}

	EffectSettings = {
		airstrike = { default = { particle = "effects/surface_effects/airstrike_default", audio = "game_airstrike_explosion" } },
		plasma = { default = { particle = "effects/generated/wep_plasma_explosion_01" } },
		jumppack_land = { default = { particle = "effects/surface_effects/jumppack_land" } },
	}

	StatusTemplateSettings = {
		flashbang_stun = { duration = 3, element = "generic_stun", status_name = "stun", amount = 1 },
		flashbang_slow = { duration = 3, element = "generic_stun", status_name = "slow", amount = 0.75 },
		bullet_stun = { duration = 0.3, element = "generic_stun", status_name = "slow", amount = 0.9 },
	}

	local dp1 = { _alive = true, _owned = true, x = 10, y = 20, z = 0, _rot = { fx = 1, fy = 0, fz = 0 }, _comps = { character = true, health = true, status = true } }
	local dp2_local = { _alive = true, _owned = true, x = 11, y = 20, z = 0, _rot = { fx = 0, fy = 1, fz = 0 }, _comps = { character = true, health = true, status = true } }
	local dp_remote = { _alive = true, _owned = false, _peer = "peer_2", x = 11, y = 20.5, z = 0, _rot = { fx = 0, fy = 1, fz = 0 }, _comps = { character = true, health = true, status = true } }
	local de_local_a = { _alive = true, _owned = true, x = 11.2, y = 20, z = 0, _comps = { enemy = true, health = true, status = true } }
	local de_local_b = { _alive = true, _owned = true, x = 11.5, y = 20.2, z = 0, _comps = { enemy = true, health = true, status = true } }
	local de_remote = { _alive = true, _owned = false, _peer = "peer_host", x = 11.3, y = 19.8, z = 0, _comps = { enemy = true, health = true, status = true } }
	local de_dead = { _alive = true, _owned = true, x = 11.1, y = 20, z = 0, _comps = { enemy = true, health = true, status = true } }

	local w_saber = {
		_alive = true, _owned = true, _is_a = "equipment/wep_saber_01", x = 10, y = 20, z = 0, _rot = { fx = 1, fy = 0, fz = 0 },
		_settings = { weapon_info = { attributes = { sword = true, sidearm = true } } },
	}
	local w_rifle = {
		_alive = true, _owned = true, _is_a = "equipment/wep_ar_01", x = 10, y = 20, z = 0, _rot = { fx = 1, fy = 0, fz = 0 },
		_settings = { weapon_info = { attributes = { semi_automatic = true } } },
	}
	local w_enemy_claw = {
		_alive = true, _owned = true, x = 11.2, y = 20, z = 0, _rot = { fx = -1, fy = 0, fz = 0 },
		_comps = { enemy = true, health = true, melee = true },
	}

	Unit = {
		alive = function(u) return type(u) == "table" and u._alive == true end,
		is_a = function(u, p) return type(u) == "table" and u._is_a == p end,
		world_position = function(u) return dv(u.x or 0, u.y or 0, u.z or 0) end,
		world_rotation = function(u) return u._rot or { fx = 0, fy = 1, fz = 0 } end,
	}
	Actor = { unit = function(a) return type(a) == "table" and a.unit or nil end }
	TempTableFactory = { get_map = function(_, k1, v1, k2, v2) return { [k1] = v1, [k2] = v2 } end }
	LuaSettingsManager = { get_settings_by_unit = function(_, u) return type(u) == "table" and u._settings or nil end }

	local D_STATUS_CMD = {}
	local D_RPC_LOG = {}
	local D_EXP_LOG = {}
	local D_DMG_LOG = {}
	local D_LOGS = {}
	local D_ZERO_FIRST_DMG = false
	local D_THROW_MELEE = false

	HellBoxLog = function(cat, msg, lvl)
		D_LOGS[#D_LOGS + 1] = { cat = cat, msg = msg, lvl = lvl }
	end

	local d_char_masters = {
		[dp1] = { state = { current_state = CharacterStateMelee } },
		[dp2_local] = { state = { current_state = CharacterStateIdle } },
	}
	local d_health_slaves = {
		[dp1] = { state = { hitpoints = 100, max_hitpoints = 100, is_dead = false } },
		[dp2_local] = { state = { hitpoints = 100, max_hitpoints = 100, is_dead = false } },
		[dp_remote] = { state = { hitpoints = 100, max_hitpoints = 100, is_dead = false } },
		[de_local_a] = { state = { hitpoints = 150, max_hitpoints = 150, is_dead = false } },
		[de_local_b] = { state = { hitpoints = 150, max_hitpoints = 150, is_dead = false } },
		[de_remote] = { state = { hitpoints = 150, max_hitpoints = 150, is_dead = false } },
		[de_dead] = { state = { hitpoints = 0, max_hitpoints = 100, is_dead = true } },
	}

	EntityAux = {
		has_component = function(u, c) return type(u) == "table" and type(u._comps) == "table" and u._comps[c] == true end,
		has_component_any = function(u, ...)
			for i = 1, select("#", ...) do
				local c = select(i, ...)
				if type(u) == "table" and type(u._comps) == "table" and u._comps[c] == true then return true end
			end
			return false
		end,
		has_component_master = function(u, c)
			return type(u) == "table" and u._owned == true and type(u._comps) == "table" and u._comps[c] == true
		end,
		owned = function(u) return type(u) == "table" and u._owned == true end,
		owner = function(u) return type(u) == "table" and u._peer or nil end,
		state = function(u, c)
			if c == "character" then return { extra_melee_power = 0 } end
			if c == "health" and d_health_slaves[u] then return d_health_slaves[u].state end
			return nil
		end,
		state_master = function(u, c)
			if c == "character" and d_char_masters[u] then return d_char_masters[u].state end
			if c == "health" and u._owned and d_health_slaves[u] then return d_health_slaves[u].state end
			return nil
		end,
		queue_command_master = function(u, comp, cmd, arg)
			if comp == "status" and cmd == "add_status" then
				D_STATUS_CMD[#D_STATUS_CMD + 1] = { u = u, tpl = arg.status_effect, att = arg.attacker_unit, own = arg.owner_unit }
			end
		end,
		queue_command_interface = function(target, iface, cmd, data)
			D_DMG_LOG[#D_DMG_LOG + 1] = { target = target, iface = iface, cmd = cmd, data = data, power_at_call = data.power }
			if D_ZERO_FIRST_DMG and #D_DMG_LOG == 1 then
				data.power = 0 -- 模拟首个目标护盾破盾清零 data.power，检验浅拷贝不连坐第二个目标
			end
		end,
	}

	local d_status_comp = {
		trigger_rpc_event_to = function(_, peer, ev, target, tpl, att, own)
			D_RPC_LOG[#D_RPC_LOG + 1] = { peer = peer, ev = ev, target = target, tpl = tpl, att = att, own = own }
		end,
	}

	local d_explosion_mgr = {
		do_explosion = function(_, ign, box, info, att, own)
			D_EXP_LOG[#D_EXP_LOG + 1] = { ign = ign, box = box, info = info, att = att, own = own }
		end,
	}

	local d_state = {
		players = {},
		explosion_manager = d_explosion_mgr,
		entity_manager = {
			components = { status = d_status_comp },
			component_name_to_contexts = {
				character = { master = d_char_masters, slave = {} },
				health = { master = {}, slave = d_health_slaves },
			},
		},
	}

	Boot = {
		state_machine = {
			get_current_state_name = function() return "game" end,
			get_current_state = function() return d_state end,
		},
	}

	-- 原版 MeleeComponent 精确桩（忠实还原 lua__components__melee_component.lua L11-102）
	local function make_vanilla_melee_class()
		local MC = {}
		MC.__index = MC
		function MC:do_damage(dmg_data, origin, hit_unit, hit_pos)
			dmg_data.angle_hit = 0
			EntityAux.queue_command_interface(hit_unit, "damageable", "do_damage", dmg_data)
		end
		function MC:overlap_callback(ctx_pair, actors)
			if D_THROW_MELEE then error("simulated melee boom") end
			local m_unit, m_ctx = unpack(ctx_pair)
			local st = m_ctx.state
			local minfo = st.melee_info
			local origin = Unit.world_position(m_unit, 0)
			local fwd = Quaternion.forward(Unit.world_rotation(m_unit, 0))
			local best_score = math.huge
			local best = nil
			local dmg_data = {
				power = (minfo.power or 50) + (st.extra_melee_power or 0),
				armorpiercing = minfo.armorpiercing,
				angle_incidence = 0,
				owner_unit = st.wielder or m_unit,
				attacker_unit = m_unit,
				damage_type = "melee",
			}
			for _, actor in ipairs(actors or {}) do
				local hu = Actor.unit(actor)
				if hu and Unit.alive(hu) and hu ~= m_unit and hu ~= st.wielder and EntityAux.has_component(hu, "health") then
					local hp = Unit.world_position(hu, 0)
					if minfo.hit_all then
						dmg_data.attacker_unit = m_unit
						self:do_damage(dmg_data, origin, hu, hp)
						st.melee_hit = true
					else
						local dir = Vector3.normalize(hp - origin)
						local dot = Vector3.dot(dir, fwd)
						local score = Vector3.length(hp - origin) - dot
						if score < best_score then
							best_score = score
							best = TempTableFactory:get_map("hit_unit", hu, "hit_unit_pos", hp)
						end
					end
				end
			end
			if best then
				self:do_damage(dmg_data, origin, best.hit_unit, best.hit_unit_pos)
				st.melee_hit = true
			end
		end
		return MC
	end

	local function clear_d_logs()
		D_STATUS_CMD = {}
		D_RPC_LOG = {}
		D_EXP_LOG = {}
		D_DMG_LOG = {}
		if type(CustomModifiersMod) == "table" and type(CustomModifiersMod.frame_explosions) == "number" then
			CustomModifiersMod.frame_explosions = 0
		end
	end

	-- ------------------------------------------------------------------------
	-- 测试 30：K06 延迟幂等补装 / 类表替换重装 / better_perks 顺序兼容 + K05 new_substate 防护
	-- ------------------------------------------------------------------------
	MeleeComponent = nil
	WorldManager:update(1.0) -- 无 MeleeComponent 不报错
	MeleeComponent = make_vanilla_melee_class()
	D_LOGS = {}
	WorldManager:update(1.0)
	local logged_melee = false
	for _, entry in ipairs(D_LOGS) do
		if type(entry.msg) == "string" and entry.msg:find("MeleeComponent.overlap_callback", 1, true) then
			logged_melee = true
		end
	end
	check(MeleeComponent._hb_ctl_melee == true and logged_melee,
		"K06 lazily installs MeleeComponent.overlap_callback hook on tick with first-install log")

	-- 类表替换后自动重装
	MeleeComponent = make_vanilla_melee_class()
	WorldManager:update(1.0)
	check(MeleeComponent._hb_ctl_melee == true, "K06 re-installs hook when MeleeComponent class table is replaced")

	-- 模拟 better_perks 在我之后安装 _hb_bp_melee2（仅打最多 2 目标且看 minfo.hit_all）：下一帧我方重包在外层且 10 帧稳定不互包
	local bp_calls = 0
	do
		local inner_ov = MeleeComponent.overlap_callback
		MeleeComponent.overlap_callback = function(self, ctx_pair, actors)
			bp_calls = bp_calls + 1
			local _, m_ctx = unpack(ctx_pair)
			local minfo = m_ctx.state.melee_info
			if minfo.hit_all then
				return inner_ov(self, ctx_pair, actors)
			end
			-- 模拟强臂只打前 2 个
			local n = 0
			for _, a in ipairs(actors or {}) do
				local hu = Actor.unit(a)
				if hu and n < 2 then
					n = n + 1
					self:do_damage({ power = 150, damage_type = "melee" }, dv(0, 0, 0), hu, Unit.world_position(hu, 0))
					m_ctx.state.melee_hit = true
				end
			end
		end
		MeleeComponent._hb_bp_melee2 = true
	end
	WorldManager:update(1.0)
	local stable_mc_ov = MeleeComponent.overlap_callback
	local mc_stable = true
	for _ = 1, 10 do
		WorldManager:update(0.016)
		if MeleeComponent.overlap_callback ~= stable_mc_ov then mc_stable = false end
	end
	check(MeleeComponent._hb_ctl_melee_bp == true and mc_stable,
		"K06 wraps outer to better_perks _hb_bp_melee2 and stays stable across 10 ticks")

	-- 检验审查保留的 K05 chain_dive st.new_substate ~= nil 防护
	CustomModifiersMod.apply_mods("k05_dive_on=1;k05_dive_chain_on=1")
	local guard_ctx = {
		state = {
			new_state = nil, new_substate = CharacterSubstateIdle, dive_get_up = true,
			input = { dodge = true }, dive_timer = 1.0,
		},
		settings = { character_info = { dive_duration = 0.8 } },
	}
	check(C._try_k05_chain_dive(dp1, guard_ctx, nil, true) == false,
		"K05 chain_dive preserves reviewer st.new_substate ~= nil guard")
	CustomModifiersMod.apply_mods("reset")

	-- 使用干净原版类表测 E029/E030/E031 细节（再另测一份带 better_perks 的）
	MeleeComponent = make_vanilla_melee_class()
	WorldManager:update(1.0)
	local mc_inst = setmetatable({ explosion_manager = d_explosion_mgr }, MeleeComponent)

	-- ------------------------------------------------------------------------
	-- 测试 31：K06 E029 近战冲击波（命中/挥空/位置/排除自己/3种特效+can_get降级/范围下限/冷却/预算/远端/怪）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k06_shock_on=1;k06_shock_rad=2.50;k06_shock_dmg=80;k06_shock_fx=micro_blast;k06_shock_cd=0.50")
	local rifle_minfo = { power = 50, radius = 1.0, duration = 0.33, center_distance = 1.0 }
	local st_r = { wielder = dp1, melee_info = rifle_minfo, extra_melee_power = 0, melee_hit = false }
	clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	check(#D_EXP_LOG == 0 and #(C._k06_shock_queue or {}) == 1,
		"E029 queues shockwave in PhysX overlap_callback without synchronous re-entrant do_explosion")
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 1 and D_EXP_LOG[1].ign == dp1 and D_EXP_LOG[1].att == dp1 and D_EXP_LOG[1].own == dp1
		and D_EXP_LOG[1].info.ignore_self == true and approx(D_EXP_LOG[1].info.blast_radius, 2.5)
		and D_EXP_LOG[1].info.center_power == 80 and D_EXP_LOG[1].info.blast_power == 52
		and approx(D_EXP_LOG[1].box.x, 11.0) and approx(D_EXP_LOG[1].box.y, 20.0)
		and D_EXP_LOG[1].info.effect == "effects/generated/wep_canister_blast"
		and D_EXP_LOG[1].info.audio == "wep_handgrenade" and rifle_minfo.explosive_info == nil,
		"E029 hit fires shockwave on main-frame tick at wielder+fwd*center_distance, excludes wielder, micro_blast FX, no explosive_info mutation")

	-- 冷却内（+0.2s < 0.5s）不重炸
	D_TIME = D_TIME + 0.2
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 0, "E029 respects k06_shock_cd=0.5s cooldown")

	-- 冷却过后挥空不炸（即使 st_r.melee_hit 残余为 true 也不因挥空触发）
	D_TIME = D_TIME + 0.5
	st_r.melee_hit = true; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, {})
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 0, "E029 NEVER fires shockwave on whiff")

	-- 特效风格：plasma_wave / jump_dust / micro_blast 资源缺失逐级降级
	CustomModifiersMod.apply_mods("k06_shock_on=1;k06_shock_fx=plasma_wave;k06_shock_cd=0.20")
	D_TIME = D_TIME + 1.0; st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 1 and D_EXP_LOG[1].info.effect == "effects/generated/wep_plasma_explosion_01",
		"E029 plasma_wave selects wep_plasma_explosion_01")

	CustomModifiersMod.apply_mods("k06_shock_on=1;k06_shock_fx=jump_dust;k06_shock_cd=0.20")
	D_TIME = D_TIME + 1.0; st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 1 and D_EXP_LOG[1].info.effect == "effects/surface_effects/jumppack_land",
		"E029 jump_dust selects jumppack_land")

	CustomModifiersMod.apply_mods("k06_shock_on=1;k06_shock_fx=micro_blast;k06_shock_rad=1.00;k06_shock_dmg=30;k06_shock_cd=0.20")
	D_CAN_GET = { ["effects/wep_impactgrenade_explosion"] = true, ["effects/surface_effects/airstrike_default"] = true }
	D_TIME = D_TIME + 1.0; st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 1 and D_EXP_LOG[1].info.effect == "effects/wep_impactgrenade_explosion"
		and approx(D_EXP_LOG[1].info.blast_radius, 1.0) and approx(D_EXP_LOG[1].info.center_radius, 0.5)
		and D_EXP_LOG[1].info.center_power == 30 and D_EXP_LOG[1].info.blast_power == 20,
		"E029 micro_blast falls back via Application.can_get and supports min range 1.0m / 30 dmg")

	D_CAN_GET = { ["effects/surface_effects/airstrike_default"] = true }
	D_TIME = D_TIME + 1.0; st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 1 and D_EXP_LOG[1].info.effect == "effects/surface_effects/airstrike_default",
		"E029 micro_blast falls back to global EffectSettings.airstrike_default when weapon particles unloaded")
	D_CAN_GET = nil

	-- 帧预算护栏（CustomModifiersMod.frame_explosions >= 4）拦住且不误上冷却
	D_TIME = D_TIME + 1.0; st_r.melee_hit = false; clear_d_logs()
	CustomModifiersMod.frame_explosions = 4
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 0 and (C._k06_shock_cd[dp1] or 0) <= D_TIME,
		"E029 respects CustomModifiersMod.frame_explosions budget without falsely arming cooldown")
	CustomModifiersMod.frame_explosions = 0

	-- 远端从端潜兵近战命中 -> 本机不触发冲击波（防 4 台机器各炸一次）
	local st_rem = { wielder = dp_remote, melee_info = rifle_minfo, extra_melee_power = 0, melee_hit = false }
	D_TIME = D_TIME + 1.0; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_rem, settings = w_rifle._settings } }, { { unit = de_local_a } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 0, "E029 does NOT fire shockwave on remote slave peer")

	-- 怪物近战命中潜兵 -> 绝不触发冲击波
	local st_enm = { wielder = nil, melee_info = { power = 30, radius = 1.5, center_distance = 1.0 }, extra_melee_power = 0, melee_hit = false }
	D_TIME = D_TIME + 1.0; clear_d_logs()
	mc_inst:overlap_callback({ w_enemy_claw, { state = st_enm } }, { { unit = dp1 } })
	WorldManager:update(0.016)
	check(#D_EXP_LOG == 0, "E029 NEVER triggers for enemy melee")
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 32：K06 E030 太刀横扫千军（仅太刀/去重/豁免队友/浅拷贝防护盾清零连坐/仅扫队友撤 melee_hit/抛错还原/强臂兼容）
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k06_saber_sweep_on=1")
	local saber_minfo = { power = 250, radius = 1.25, duration = 0.33, center_distance = 1.2 }
	local st_s = { wielder = dp1, melee_info = saber_minfo, extra_melee_power = 0, melee_hit = false }
	clear_d_logs()
	D_ZERO_FIRST_DMG = true
	mc_inst:overlap_callback(
		{ w_saber, { state = st_s, settings = w_saber._settings } },
		{ { unit = de_local_a }, { unit = de_local_a }, { unit = dp2_local }, { unit = dp_remote }, { unit = de_local_b } }
	)
	D_ZERO_FIRST_DMG = false
	check(#D_DMG_LOG == 2 and D_DMG_LOG[1].target == de_local_a and D_DMG_LOG[2].target == de_local_b
		and D_DMG_LOG[1].data ~= D_DMG_LOG[2].data and D_DMG_LOG[2].power_at_call == 250
		and saber_minfo.hit_all == nil and rawget(mc_inst, "do_damage") == nil and st_s.melee_hit == true,
		"E030 saber sweep hits all enemies once (deduped), skips teammates, clones dmg_data, restores hit_all & instance do_damage")

	-- 仅扫到被豁免的队友：0 伤害、撤销假 melee_hit、不误触发冲击波
	CustomModifiersMod.apply_mods("k06_saber_sweep_on=1;k06_shock_on=1")
	D_TIME = D_TIME + 1.0; st_s.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback(
		{ w_saber, { state = st_s, settings = w_saber._settings } },
		{ { unit = dp2_local }, { unit = dp_remote } }
	)
	check(#D_DMG_LOG == 0 and st_s.melee_hit == false and #D_EXP_LOG == 0,
		"E030 ally-only saber sweep deals 0 dmg, reverts melee_hit=false, triggers 0 shockwaves")

	-- 抛错时必须同时还原 hit_all 与 instance do_damage
	D_THROW_MELEE = true
	local ok_err = pcall(mc_inst.overlap_callback, mc_inst, { w_saber, { state = st_s, settings = w_saber._settings } }, { { unit = de_local_a } })
	D_THROW_MELEE = false
	check(not ok_err and saber_minfo.hit_all == nil and rawget(mc_inst, "do_damage") == nil,
		"E030 restores shared saber melee_info.hit_all and instance do_damage even on error")

	-- 非太刀（步枪枪托）开了太刀横扫也不能横扫（只打单目标且 hit_all 保持 nil）
	CustomModifiersMod.apply_mods("k06_saber_sweep_on=1")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback(
		{ w_rifle, { state = st_r, settings = w_rifle._settings } },
		{ { unit = de_local_a }, { unit = de_local_b } }
	)
	check(#D_DMG_LOG == 1 and rifle_minfo.hit_all == nil,
		"E030 NEVER enables sweep on non-saber weapons")

	-- 远端客机持有太刀：本机仍一致执行横扫去重与豁免队友，但不发本机冲击波/强控
	CustomModifiersMod.apply_mods("k06_saber_sweep_on=1;k06_shock_on=1;k06_stun_on=1")
	local st_s_rem = { wielder = dp_remote, melee_info = saber_minfo, extra_melee_power = 0, melee_hit = false }
	D_TIME = D_TIME + 1.0; clear_d_logs()
	mc_inst:overlap_callback(
		{ w_saber, { state = st_s_rem, settings = w_saber._settings } },
		{ { unit = de_local_a }, { unit = de_local_a }, { unit = dp1 }, { unit = de_local_b } }
	)
	check(#D_DMG_LOG == 2 and #D_EXP_LOG == 0 and #D_STATUS_CMD == 0 and #D_RPC_LOG == 0,
		"E030 remote saber sweeps consistently (dedup+no-ally) while E029/E031 stay silent on non-owner peer")

	-- 与 better_perks 强臂共存：太刀横扫期间 hit_all=true 让 better_perks 放行原版横扫 3 怪而非截断为 2 怪
	do
		local mc_bp = make_vanilla_melee_class()
		local orig_v = mc_bp.overlap_callback
		mc_bp.overlap_callback = function(self, ctx_pair, actors)
			local _, m_ctx = unpack(ctx_pair)
			if m_ctx.state.melee_info.hit_all then
				return orig_v(self, ctx_pair, actors)
			end
			-- 非 hit_all 时强臂最多打 2 个
			local n = 0
			for _, a in ipairs(actors or {}) do
				local hu = Actor.unit(a)
				if hu and n < 2 then
					n = n + 1
					self:do_damage({ power = 150, damage_type = "melee" }, dv(0, 0, 0), hu, Unit.world_position(hu, 0))
					m_ctx.state.melee_hit = true
				end
			end
		end
		mc_bp._hb_bp_melee2 = true
		MeleeComponent = mc_bp
		WorldManager:update(1.0)
		local inst_bp = setmetatable({ explosion_manager = d_explosion_mgr }, mc_bp)
		CustomModifiersMod.apply_mods("k06_saber_sweep_on=1")
		st_s.melee_hit = false; clear_d_logs()
		inst_bp:overlap_callback(
			{ w_saber, { state = st_s, settings = w_saber._settings } },
			{ { unit = de_local_a }, { unit = de_local_b }, { unit = de_remote } }
		)
		check(#D_DMG_LOG == 3 and saber_minfo.hit_all == nil,
			"E030 outer wrapper lets saber sweep hit all 3 enemies even with better_perks Strong Arm active")
	end
	MeleeComponent = make_vanilla_melee_class()
	WorldManager:update(1.0)
	mc_inst = setmetatable({ explosion_manager = d_explosion_mgr }, MeleeComponent)
	CustomModifiersMod.apply_mods("reset")

	-- ------------------------------------------------------------------------
	-- 测试 33：K06 E031 近战命中强控（重晕/轻顿/本机与远端RPC/豁免队友开关/怪近战/死怪）
	-- ------------------------------------------------------------------------
	-- 1) 重晕本机敌 -> queue_command_master flashbang_stun
	CustomModifiersMod.apply_mods("k06_stun_on=1;k06_stun_level=heavy;k06_stun_no_ff_on=1")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_local_a } })
	check(#D_STATUS_CMD == 1 and D_STATUS_CMD[1].u == de_local_a and D_STATUS_CMD[1].tpl == "flashbang_stun" and #D_RPC_LOG == 0,
		"E031 heavy stuns local master enemy with flashbang_stun")

	-- 2) 轻顿远端主机敌 -> rpc_add_status_request bullet_stun
	CustomModifiersMod.apply_mods("k06_stun_on=1;k06_stun_level=light;k06_stun_no_ff_on=1")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_remote } })
	check(#D_STATUS_CMD == 0 and #D_RPC_LOG == 1 and D_RPC_LOG[1].peer == "peer_host"
		and D_RPC_LOG[1].ev == "rpc_add_status_request" and D_RPC_LOG[1].target == de_remote and D_RPC_LOG[1].tpl == "bullet_stun",
		"E031 light sends rpc_add_status_request bullet_stun to remote enemy owner")

	-- 3) 豁免队友开 -> 打中队友不加状态
	CustomModifiersMod.apply_mods("k06_stun_on=1;k06_stun_level=heavy;k06_stun_no_ff_on=1")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = dp_remote } })
	check(#D_STATUS_CMD == 0 and #D_RPC_LOG == 0, "E031 no_ff=1 skips teammate")

	-- 4) 豁免队友关 + heavy -> 远端队友走 RPC flashbang_slow（因潜兵原生 stun.immune=true），本地 2P 直发 flashbang_slow
	CustomModifiersMod.apply_mods("k06_stun_on=1;k06_stun_level=heavy;k06_stun_no_ff_on=0")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = dp_remote } })
	check(#D_RPC_LOG == 1 and D_RPC_LOG[1].peer == "peer_2" and D_RPC_LOG[1].tpl == "flashbang_slow",
		"E031 no_ff=0 heavy sends flashbang_slow via RPC to remote teammate (Helldivers immune to stun)")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = dp2_local } })
	check(#D_STATUS_CMD == 1 and D_STATUS_CMD[1].u == dp2_local and D_STATUS_CMD[1].tpl == "flashbang_slow",
		"E031 no_ff=0 heavy applies flashbang_slow locally to local 2P teammate")

	-- 5) 豁免队友关 + light -> 远端队友走 RPC bullet_stun
	CustomModifiersMod.apply_mods("k06_stun_on=1;k06_stun_level=light;k06_stun_no_ff_on=0")
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = dp_remote } })
	check(#D_RPC_LOG == 1 and D_RPC_LOG[1].peer == "peer_2" and D_RPC_LOG[1].tpl == "bullet_stun",
		"E031 no_ff=0 light sends bullet_stun via RPC to remote teammate")

	-- 6) 死怪跳过 / 怪物近战不晕潜兵
	st_r.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_rifle, { state = st_r, settings = w_rifle._settings } }, { { unit = de_dead } })
	check(#D_STATUS_CMD == 0 and #D_RPC_LOG == 0, "E031 skips dead target")
	st_enm.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback({ w_enemy_claw, { state = st_enm } }, { { unit = dp1 } })
	check(#D_STATUS_CMD == 0 and #D_RPC_LOG == 0, "E031 NEVER triggers on enemy melee")

	-- ------------------------------------------------------------------------
	-- 测试 34：K06 三合一联动 + 门禁（play_blocked / HellBoxAlive）+ 冷却剪枝与跨局清理
	-- ------------------------------------------------------------------------
	CustomModifiersMod.apply_mods("k06_shock_on=1;k06_shock_rad=3.0;k06_shock_dmg=120;k06_shock_fx=plasma_wave;k06_shock_cd=0.3;k06_saber_sweep_on=1;k06_stun_on=1;k06_stun_level=heavy;k06_stun_no_ff_on=1")
	D_TIME = D_TIME + 1.0; st_s.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback(
		{ w_saber, { state = st_s, settings = w_saber._settings } },
		{ { unit = de_local_a }, { unit = de_local_a }, { unit = dp2_local }, { unit = de_remote } }
	)
	WorldManager:update(0.016)
	check(#D_DMG_LOG == 2 and #D_STATUS_CMD == 1 and D_STATUS_CMD[1].u == de_local_a
		and #D_RPC_LOG == 1 and D_RPC_LOG[1].target == de_remote
		and #D_EXP_LOG == 1 and approx(D_EXP_LOG[1].box.x, 11.2) and D_EXP_LOG[1].info.center_power == 120,
		"K06 combo: saber sweep + stun (local+RPC) + single shockwave at center_distance=1.2, ally untouched")

	-- play_blocked 全部自动停
	PLAY_BLOCKED = true
	D_TIME = D_TIME + 1.0; st_s.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback(
		{ w_saber, { state = st_s, settings = w_saber._settings } },
		{ { unit = de_local_a }, { unit = de_local_b } }
	)
	check(#D_DMG_LOG == 1 and #D_EXP_LOG == 0 and #D_STATUS_CMD == 0 and #D_RPC_LOG == 0,
		"K06 play_blocked disables sweep, shockwave, and stun")
	PLAY_BLOCKED = false

	-- HellBoxAlive 关掉全部自动停
	HellBoxAlive._on = false
	D_TIME = D_TIME + 1.0; st_s.melee_hit = false; clear_d_logs()
	mc_inst:overlap_callback(
		{ w_saber, { state = st_s, settings = w_saber._settings } },
		{ { unit = de_local_a }, { unit = de_local_b } }
	)
	check(#D_DMG_LOG == 1 and #D_EXP_LOG == 0 and #D_STATUS_CMD == 0 and #D_RPC_LOG == 0,
		"K06 HellBoxAlive off disables sweep, shockwave, and stun")
	HellBoxAlive._on = true

	-- 冷却表 5 秒周期剪枝 + StateGame:on_exit 清空
	C._k06_shock_cd[dp1] = D_TIME - 0.1
	C._k06_shock_prune_acc = 4.9
	WorldManager:update(0.2)
	check(C._k06_shock_cd[dp1] == nil, "K06 prune_k06_cd removes expired cooldown entries")

	C._k06_shock_cd[dp1] = D_TIME + 99
	C._k06_shock_depth = 2
	C._k06_shock_queue = { { wielder = dp1, x = 1, y = 2, z = 0, dmg = 80, rad = 2.5, fx = "micro_blast" } }
	StateGame:on_exit()
	check(next(C._k06_shock_cd) == nil and C._k06_shock_depth == 0 and #(C._k06_shock_queue or {}) == 0,
		"StateGame.on_exit clears K06 _k06_shock_cd, _k06_shock_queue and resets _k06_shock_depth")
	CustomModifiersMod.apply_mods("reset")
end

print(string.format("HELLBOX_CONTROLS_CHECK: PASS=%d FAIL=%d", pass, fail))
if fail > 0 then os.exit(1) end
