-- tools/hellbox_agent1_regression_check.lua
-- Agent 1 全量回归校验：覆盖任务 1~5（Boss 居中与 30% 血量、Homing 防零向量闪退、VIP 联机等全员与公平随机与清理、
-- Juggernaut 同步、越打越大从端同步、手持/背负/搬运防过小与防二次缩放、战备球/手雷/火箭主客机一致与脱手重缩放）。
-- 运行方式：luajit tools/hellbox_agent1_regression_check.lua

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
	return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (eps or 1e-3)
end

-- ============================================================================
-- 1. 构造引擎桩环境并加载 hellbox_bus.lua + custom_modifiers.lua
-- ============================================================================
local SIM_TIME = 100.0
os.getenv = function() return nil end
Application = {
	time_since_launch = function() return SIM_TIME end,
	can_get = function() return true end,
	resolution = function() return 1920, 1080 end,
}
function HellBoxLog() end
REAL_TIME_DT = 0.016
ENGINE_DT = 0.016

local function vec3(x, y, z)
	return { x = x or 0, y = y or 0, z = z or 0 }
end
Vector3 = setmetatable({
	zero = function() return vec3(0, 0, 0) end,
	up = function() return vec3(0, 0, 1) end,
	forward = function() return vec3(0, 1, 0) end,
	length = function(v)
		return math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
	end,
	normalize = function(v)
		local l = math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
		if l < 1e-8 then return vec3(0, 0, 0) end
		return vec3((v.x or 0) / l, (v.y or 0) / l, (v.z or 0) / l)
	end,
	distance = function(a, b)
		return math.sqrt(((a.x or 0) - (b.x or 0)) ^ 2 + ((a.y or 0) - (b.y or 0)) ^ 2 + ((a.z or 0) - (b.z or 0)) ^ 2)
	end,
}, {
	__call = function(_, x, y, z) return vec3(x, y, z) end,
})
Vector2 = function(x, y) return { x = x or 0, y = y or 0 } end
Vector3Aux = {
	box = function(t, v) t = t or {}; t.x, t.y, t.z = v.x, v.y, v.z; return t end,
	unbox = function(t) return vec3(t.x, t.y, t.z) end,
}
Quaternion = {
	identity = function() return { x = 0, y = 0, z = 0, w = 1 } end,
	look = function(v)
		local l = math.sqrt((v.x or 0) ^ 2 + (v.y or 0) ^ 2 + (v.z or 0) ^ 2)
		assert(l > 1e-6, "Quaternion.look received ZERO vector!")
		return { x = 0, y = 0, z = 0, w = 1 }
	end,
	normalize = function(q) return q end,
}
Matrix4x4 = {
	x = function(m) return vec3(m.ws or 1, 0, 0) end,
}
Color = function(a, r, g, b) return { a, r, g, b } end
Actor = { set_velocity = function() end }

local function mk_unit(opts)
	opts = opts or {}
	local u = {
		_alive = true,
		_pos = vec3(opts.x or 0, opts.y or 0, opts.z or 0),
		_nodes = opts.nodes or { [0] = { parent = -1, ls = 1.0 } },
		_actors = opts.actors or 0,
		_parent_scale = opts.parent_scale or 1.0,
		_owner_peer = opts.owner_peer,
		_owned = opts.owned ~= false,
		_comps = opts.comps or {},
		_settings_path = opts.settings_path or "",
	}
	return u
end

Unit = {
	alive = function(u) return type(u) == "table" and u._alive == true end,
	world_position = function(u) return u._pos end,
	local_position = function(u) return u._pos end,
	set_local_position = function(u, n, p) u._pos = p end,
	local_scale = function(u, n)
		local nd = u._nodes[n or 0]
		local s = nd and nd.ls or 1.0
		return vec3(s, s, s)
	end,
	set_local_scale = function(u, n, v)
		n = n or 0
		if n == 0 and (u._actors or 0) > 0 then
			u._bad_root_scale_with_actor = true
		end
		u._nodes[n] = u._nodes[n] or { parent = (n == 0 and -1 or 0), ls = 1.0 }
		u._nodes[n].ls = v.x
	end,
	world_pose = function(u, n)
		local nd = u._nodes[n or 0]
		local ls = nd and nd.ls or 1.0
		return { ws = (u._parent_scale or 1.0) * ls }
	end,
	num_scene_graph_items = function(u)
		local mx = 0
		for k in pairs(u._nodes) do if k > mx then mx = k end end
		return mx + 1
	end,
	scene_graph_parent = function(u, i)
		return u._nodes[i] and u._nodes[i].parent or -1
	end,
	num_actors = function(u) return u._actors or 0 end,
	actor = function(u) return (u._actors or 0) > 0 and {} or nil end,
	get_data = function(u, k) return k == "settings_path" and u._settings_path or nil end,
}

EntityAux = {
	has_component = function(u, c) return type(u) == "table" and u._comps[c] ~= nil end,
	state = function(u, c) return type(u) == "table" and u._comps[c] or nil end,
	owned = function(u) return type(u) == "table" and u._owned == true end,
	owner = function(u) return type(u) == "table" and u._owner_peer or nil end,
}

-- 模拟需要被 custom_modifiers 挂钩的原版组件
ThrowableComponent = {
	update_masters = function() end,
	update_slaves = function() end,
	command_master = function(self, unit, ctx, msg, data)
		if msg == "thrown" then
			-- 模拟原版 ThrowableComponent.command_master("thrown") 创建动态 PhysX 刚体并覆写 node 0 为 1.0
			unit._actors = 1
			unit._nodes[0].ls = 1.0
		end
	end,
}
ExplosiveComponent = {
	command_master = function() end,
	update_slaves = function() end,
}
HomingComponent = {
	update_masters = function(self, contexts, dt)
		-- 模拟原版 HomingComponent.update_masters L289/339-340：rotate_with_velocity=false 时向 Quaternion.look 传入水平方向
		for u, ctx in pairs(contexts) do
			local st = ctx.state
			if st and st.homing_info and not st.homing_info.rotate_with_velocity then
				local dir
				if st.target_unit and Unit.alive(st.target_unit) then
					local tp = Unit.world_position(st.target_unit, 0)
					dir = Vector3.normalize(vec3(tp.x - st.position.x, tp.y - st.position.y, tp.z - st.position.z))
				else
					dir = Vector3.normalize(st.velocity)
				end
				dir.z = 0
				Quaternion.normalize(Quaternion.look(dir))
			end
		end
	end,
	update_slaves = function() end,
	command_master = function() end,
}
EquipmentComponent = { update_slaves = function() end }
InventoryComponent = { command_master = function() end, update_slaves = function() end }
ObjectiveCarryObjectComponent = { update_slaves = function() end }
HealthComponent = { command_master = function() end, update_slaves = function() end }
MeleeComponent = { update_slaves = function() end }
EnemyUtility = { walk_towards_target_and_melee = function() end }
LauncherComponent = { do_fire = function() end }
StateGame = { on_exit = function() end, on_player_death = function() end }
HellBoxPlay = { host_vip_idx = nil, host_jugg_idx = nil }

local CUR_STATE = nil
Boot = {
	state_machine = {
		get_current_state_name = function() return CUR_STATE and "game" or "menu" end,
		get_current_state = function() return CUR_STATE end,
	},
}
local LOBBY_MEMBERS = { "peer1", "peer2", "peer3", "peer4" }
NetworkGlobal = {
	lobby = {
		members = function() return LOBBY_MEMBERS end,
		lobby_host = function() return "peer1" end,
	},
}

dofile("mod/src/hellbox_bus.lua")
dofile("mod/src/custom_modifiers.lua")
local CM = CustomModifiersMod

local function mk_player(slot, name, peer, owned, x)
	local av = mk_unit({
		x = x or (slot * 2), y = 0, z = 0,
		owner_peer = peer, owned = owned,
		comps = {
			character = {},
			health = { hitpoints = 100, max_hitpoints = 100, constitution = -50, is_dead = false },
			inventory = { held_grenade = nil, grenade_thrown = false, grenades = {} },
		},
	})
	return {
		name = name,
		player_go = {
			exists = function() return true end,
			owned = function() return owned end,
			owner = function() return peer end,
			has = function(_, f) return f == "name" end,
			get = function(_, f) return f == "name" and name or av end,
		},
		_av = av,
	}
end

-- 触发一次 tick 安装所有组件挂钩
local p1 = mk_player(1, "Host", "peer1", true, 0)
local p2 = mk_player(2, "Guest2", "peer2", false, 5)
local p3 = mk_player(3, "Guest3", "peer3", false, 10)
local p4 = mk_player(4, "Guest4", "peer4", false, 15)
CUR_STATE = {
	is_server = true,
	generated_level = { enemy = "cyborgs", seed = 12345 },
	players = { p1 },
	entity_manager = { get_slave_entities = function() return {} end },
}
CM.tick(0.05)

-- ============================================================================
-- T2.1: HomingComponent.update_masters 纵深防崩（better_gear 轨道激光清零速度 / 重合目标）
-- ============================================================================
do
	local tgt = mk_unit({ x = 10, y = 20, z = 0 })
	local laser1 = mk_unit({ x = 10, y = 20, z = 0 })
	local laser2 = mk_unit({ x = 5, y = 5, z = 0 })
	local ok_h, err_h = pcall(HomingComponent.update_masters, HomingComponent, {
		[laser1] = { state = { homing_info = { rotate_with_velocity = false }, position = { x = 10, y = 20, z = 0 }, velocity = { x = 0, y = 0, z = 0 }, target_unit = tgt } },
		[laser2] = { state = { homing_info = { rotate_with_velocity = false }, position = { x = 5, y = 5, z = 0 }, velocity = { x = 0, y = 0, z = 0 }, target_unit = nil } },
	}, 0.016)
	check(ok_h == true, "T2.1 HomingComponent guards zero velocity & coincident target against Quaternion.look(0,0,0): " .. tostring(err_h))
end

-- ============================================================================
-- T3.1: VIP 联机等全员落地（lobby:members=4，房主先落地不抢锁）+ 全员公平随机 + 关 VIP 清空 + wipe 后不重选
-- ============================================================================
do
	CM.reset_session(false)
	CM.apply_mods("vip_mode=1;vip_pick=random;vip_scale=2.2;vip_on_death=wipe")
	CUR_STATE.is_server = true
	CUR_STATE.players = { p1 } -- 仅房主落地，但 lobby 有 4 人
	for _ = 1, 5 do CM.tick(0.5) end
	check(CM.vip_unit == nil and CM.vip_slot_idx == nil, "T3.1a VIP waits when lobby has 4 members and only host spawned")

	-- 4 人全部落地 -> 立即选出 VIP
	CUR_STATE.players = { p1, p2, p3, p4 }
	CM.tick(0.05)
	check(CM.vip_unit ~= nil and CM.vip_slot_idx ~= nil, "T3.1b VIP picks immediately once all 4 lobby members spawn")

	-- 多次重选验证不会总是锁死在房主（slot 1）
	local seen_slots = {}
	for i = 1, 40 do
		SIM_TIME = SIM_TIME + 0.137
		CM.vip_unit = nil
		CM.vip_slot_idx = nil
		CM.vip_wait_acc = 0
		CM.tick(0.05)
		if CM.vip_slot_idx then seen_slots[CM.vip_slot_idx] = true end
	end
	local distinct = 0
	for _ in pairs(seen_slots) do distinct = distinct + 1 end
	check(distinct >= 3, "T3.1c VIP random distributes across multiple players, not locked on host (distinct=" .. tostring(distinct) .. ")")

	-- wipe 触发 vip_fail_sent=true 后，VIP 死亡期间不重选替代 VIP
	CM.vip_unit = nil
	CM.vip_fail_sent = true
	CM.tick(0.05)
	check(CM.vip_unit == nil, "T3.1d VIP does NOT pick replacement after vip_fail_sent=true")

	-- 关闭 vip_mode 立即清空残留状态
	CM.vip_unit = p1._av
	CM.vip_slot_idx = 1
	CM.apply_mods("reset")
	check(CM.vip_unit == nil and CM.vip_slot_idx == nil and CM.vip_fail_sent == false, "T3.1e Turning off vip_mode clears vip_unit/vip_slot_idx/vip_fail_sent")

	-- 客机端等待房主 host_vip_idx，不抢先本地选人；收到 host_vip_idx=3 立刻锁定 P3
	CM.reset_session(false)
	CM.apply_mods("vip_mode=1;vip_pick=random;vip_scale=2.2")
	CUR_STATE.is_server = false
	HellBoxPlay.host_vip_idx = nil
	CM.tick(0.5)
	check(CM.vip_unit == nil, "T3.1f Client waits for host_vip_idx instead of picking conflicting local VIP")
	HellBoxPlay.host_vip_idx = 3
	CM.tick(0.05)
	check(CM.vip_unit == p3._av and CM.vip_slot_idx == 3, "T3.1g Client locks onto host_vip_idx=3 (P3)")
	HellBoxPlay.host_vip_idx = nil
end

-- ============================================================================
-- T4.1: Boss 入侵默认血量 0.3（原血量 30%）+ Boss 名字居中绘制
-- ============================================================================
do
	CM.apply_mods("boss_on=1")
	local bp = CM.boss_params()
	check(type(bp) == "table" and approx(bp.hp, 0.3), "T4.1a boss_params() default hp is 0.3, got " .. tostring(bp and bp.hp))
	CM.apply_mods("boss_on=1;boss_hp=0.5")
	local bp2 = CM.boss_params()
	check(type(bp2) == "table" and approx(bp2.hp, 0.5), "T4.1b boss_params() respects explicit boss_hp=0.5")
end

-- ============================================================================
-- T5.1: 玩家大魔王 Juggernaut 主客机同步 + 越打越大 enemy_grow_hit 从端同步
-- ============================================================================
do
	CM.reset_session(false)
	CM.apply_mods("juggernaut_mode=1;jugg_scale=2.0;enemy_grow_hit=1")
	CUR_STATE.is_server = true
	CUR_STATE.players = { p1, p2, p3, p4 }
	CM.tick(0.05)
	check(CM.jugg_unit ~= nil and CM.jugg_slot_idx ~= nil, "T5.1a Host picks Juggernaut and records jugg_slot_idx")

	CUR_STATE.is_server = false
	CM.jugg_unit = nil
	HellBoxPlay.host_jugg_idx = 2
	CM.tick(0.05)
	check(CM.jugg_unit == p2._av and CM.jugg_slot_idx == 2, "T5.1b Client syncs Juggernaut to host_jugg_idx=2")
	HellBoxPlay.host_jugg_idx = nil

	-- 越打越大从端同步：远端（非本机 owned）敌军血量下降时，客户端同样增长体型
	local rem_e = mk_unit({ owned = false, comps = { enemy = {}, health = { hitpoints = 800, old_hitpoints = 1000, max_hitpoints = 1000, is_dead = false } } })
	HealthComponent:update_slaves({ [rem_e] = { state = rem_e._comps.health } }, 0.016)
	check((CM.hit_counts[rem_e] or 0) == 1 and rem_e._nodes[0].ls > 1.05, "T5.1c enemy_grow_hit grows remote slave enemy on HP drop, ls=" .. tostring(rem_e._nodes[0].ls))
end

-- ============================================================================
-- T5.2: 手持防过小 & 防二次缩放 + 脱手扔出后 PhysX 子节点重缩放 + 战备球从端同步 + 火箭缩放
-- ============================================================================
do
	CM.reset_session(false)
	CM.apply_mods("vip_mode=1;vip_pick=p1;vip_scale=2.2;guard_scale=0.6")
	CUR_STATE.is_server = true
	CUR_STATE.players = { p1, p2 }
	CM.pulse_acc = 1.0
	CM.tick(0.05)
	check(approx(p1._av._nodes[0].ls, 2.2) and approx(p2._av._nodes[0].ls, 0.6), "T5.2 setup: P1=2.2x, P2=0.6x")

	-- (a) 手持武器：情景 1 — link_unit 已经继承了父骨骼 2.2x -> 绝不二次放大（local_scale 保持 1.0）
	local wep_inherited = mk_unit({ parent_scale = 2.2, comps = { equipment = { wielder = p1._av } } })
	EquipmentComponent:update_slaves({ [wep_inherited] = { state = wep_inherited._comps.equipment } }, 0.016)
	check(approx(wep_inherited._nodes[0].ls, 1.0), "T5.2a Equipment with inherited parent scale stays ls=1.0 (no double-scaling)")

	-- (b) 手持武器：情景 2 — link_unit 未继承缩放（parent_scale=1.0，导致在手里面是小的）-> 补齐到 2.2x；丢地上后恢复 1.0x
	local wep_small = mk_unit({ parent_scale = 1.0, comps = { equipment = { wielder = p1._av } } })
	EquipmentComponent:update_slaves({ [wep_small] = { state = wep_small._comps.equipment } }, 0.016)
	check(approx(wep_small._nodes[0].ls, 2.2), "T5.2b Equipment not inheriting parent scale is scaled up to 2.2x in hand")
	wep_small._comps.equipment.wielder = nil
	EquipmentComponent:update_slaves({ [wep_small] = { state = wep_small._comps.equipment } }, 0.016)
	check(approx(wep_small._nodes[0].ls, 1.0), "T5.2c Dropped equipment cleanly restores to 1.0x")

	-- (c) 搬运任务物（黑匣子）：搬起时补齐到 2.2x，放下后恢复 1.0x
	local box = mk_unit({ parent_scale = 1.0, comps = { objective_carry_object = { carrier = p1._av, attach_timer = 0 } } })
	ObjectiveCarryObjectComponent:update_slaves({ [box] = { state = box._comps.objective_carry_object } }, 0.016)
	check(approx(box._nodes[0].ls, 2.2), "T5.2d Carried black box scaled to 2.2x in hand")
	box._comps.objective_carry_object.carrier = nil
	ObjectiveCarryObjectComponent:update_slaves({ [box] = { state = box._comps.objective_carry_object } }, 0.016)
	check(approx(box._nodes[0].ls, 1.0), "T5.2e Dropped black box restores to 1.0x")

	-- (d) 战备球（从端无 stratagem.owner_unit！）：
	--     1) 握在手里时 InventoryComponent 记录 held_owner 并补齐手持缩放；ThrowableComponent 不提前打 done
	--     2) 扔出去时（创建 PhysX 刚体覆写 node 0 = 1.0）立刻切到子节点缩放，严禁触碰带刚体的 node 0！
	local beacon = mk_unit({
		x = 0.5, y = 0, z = 0,
		owner_peer = "peer1", owned = true, actors = 0, parent_scale = 1.0,
		nodes = { [0] = { parent = -1, ls = 1.0 }, [1] = { parent = 0, ls = 1.0 } },
		comps = { stratagem = {}, throwable = {} }, -- 刻意不写 owner_unit 模拟真实联机！
	})
	p1._av._comps.inventory.held_grenade = beacon
	p1._av._comps.inventory.grenade_thrown = false
	InventoryComponent:update_slaves({ [p1._av] = { state = p1._av._comps.inventory } }, 0.016)
	ThrowableComponent:update_masters({ [beacon] = { state = {} } }, 0.016)
	ThrowableComponent:update_masters({ [beacon] = { state = {} } }, 0.016)
	check(approx(beacon._nodes[0].ls, 2.2), "T5.2f Held stratagem beacon scaled to 2.2x in hand even without owner_unit")

	-- 扔出去！
	p1._av._comps.inventory.grenade_thrown = true
	p1._av._comps.inventory.held_grenade = nil
	InventoryComponent:update_slaves({ [p1._av] = { state = p1._av._comps.inventory } }, 0.016)
	ThrowableComponent:command_master(beacon, { settings = { throwable_info = { actor_name = "a", throw_distance_min = 5, throw_distance_max = 15 } } }, "thrown", { direction = { x = 1, y = 0, z = 0 }, power = 0.5 })
	ThrowableComponent:update_masters({ [beacon] = { state = {} } }, 0.016)
	check(beacon._bad_root_scale_with_actor ~= true, "T5.2g Thrown beacon NEVER scales node 0 when PhysX actor is active")
	check(approx(beacon._nodes[1].ls, 2.2), "T5.2h Thrown beacon scales child node to 2.2x after hand->thrown transition, got " .. tostring(beacon._nodes[1].ls))

	-- (e) 队友电脑（Slave，无 PhysX 刚体，且 stratagem.owner_unit == nil，也没经过 held_owner）-> 通过 EntityAux.owner(u) == peer1 精准匹配并同样缩子节点！
	local beacon_slave = mk_unit({
		x = 1.0, y = 0, z = 0,
		owner_peer = "peer1", owned = false, actors = 0,
		nodes = { [0] = { parent = -1, ls = 1.0 }, [1] = { parent = 0, ls = 1.0 } },
		comps = { stratagem = {}, throwable = {} },
	})
	ThrowableComponent:update_slaves({ [beacon_slave] = { state = {} } }, 0.016)
	check(approx(beacon_slave._nodes[1].ls, 2.2) and approx(beacon_slave._nodes[0].ls, 1.0), "T5.2i Slave stratagem beacon (no owner_unit) matches peer1 and scales child symmetrically to 2.2x")

	-- (f) 缩小体型（迷你护卫 P2 = 0.6x）扔带 PhysX 刚体的手雷 -> 主端与从端都缩子节点到 0.6x，严禁动 node 0！
	local mini_gren = mk_unit({
		x = 5.0, y = 0, z = 0,
		owner_peer = "peer2", owned = true, actors = 1,
		nodes = { [0] = { parent = -1, ls = 1.0 }, [1] = { parent = 0, ls = 1.0 } },
		comps = { explosive = { owner_unit = p2._av }, throwable = {} },
	})
	ThrowableComponent:update_masters({ [mini_gren] = { state = {} } }, 0.016)
	check(mini_gren._bad_root_scale_with_actor ~= true and approx(mini_gren._nodes[1].ls, 0.6), "T5.2j Mini guard (0.6x) PhysX grenade scales children to 0.6x without touching root")

	-- (g) 超级地球脚本空投的战备球（离房主 20m，无 owner_unit 且未曾手持）不误继承房主体型
	local airdrop = mk_unit({
		x = 25.0, y = 0, z = 0,
		owner_peer = "peer1", owned = false, actors = 0,
		nodes = { [0] = { parent = -1, ls = 1.0 }, [1] = { parent = 0, ls = 1.0 } },
		comps = { stratagem = {}, throwable = {} },
	})
	ThrowableComponent:update_slaves({ [airdrop] = { state = {} } }, 0.016)
	check(approx(airdrop._nodes[0].ls, 1.0) and approx(airdrop._nodes[1].ls, 1.0), "T5.2k Scripted Super Earth airdrop beacon (>4.5m from host) stays 1.0x")

	-- (h) HomingComponent 追踪火箭（无 ThrowableComponent，首帧 homing_owner_unit=nil 后延迟到达）-> 短负缓存 0.25s 后正确放大到 2.2x！
	local rocket = mk_unit({
		x = 2.0, y = 0, z = 0,
		owner_peer = nil, owned = false, actors = 0,
		nodes = { [0] = { parent = -1, ls = 1.0 } },
		comps = { homing = { homing_owner_unit = nil } },
	})
	HomingComponent:update_slaves({ [rocket] = { state = {} } }, 0.016)
	check(approx(rocket._nodes[0].ls, 1.0), "T5.2l Rocket with nil owner stays 1.0x on frame 1")
	-- 0.3s 后 GO_UPDATE 补齐 homing_owner_unit -> 绝不被 20s 死缓存卡死，立刻放大到 2.2x！
	SIM_TIME = SIM_TIME + 0.3
	rocket._comps.homing.homing_owner_unit = p1._av
	HomingComponent:update_slaves({ [rocket] = { state = {} } }, 0.016)
	check(approx(rocket._nodes[0].ls, 2.2), "T5.2m HomingComponent rocket scales to 2.2x after delayed owner_unit sync")
end

-- ============================================================================
-- T4.2 + T1.2: 独立沙箱测试 hellbox_play.lua 的 Boss 名字严格居中 & 30% 默认血量 & spawn_custom_drop 坑地拦截
-- ============================================================================
do
	local drawn_boss_texts = {}
	local drawn_boss_bars = {}
	local boss_spawned_hp = nil
	local dropped_beacons = {}
	local env = setmetatable({
		io = { open = function() return nil end },
		os = { getenv = function() return nil end, rename = function() return false end, remove = function() return false end },
		HellBoxLog = function() end,
		Application = { time_since_launch = function() return 10 end },
		Vector2 = function(x, y) return { x = x, y = y } end,
		Vector3 = setmetatable({ zero = function() return { x = 0, y = 0, z = 0 } end, up = function() return { x = 0, y = 0, z = 1 } end, length = function(v) return math.sqrt(v.x^2+v.y^2+v.z^2) end, normalize = function(v) return v end }, { __call = function(_, x, y, z) return { x = x, y = y, z = z or 0 } end }),
		Vector3Aux = { box = function(t, v) t.x, t.y, t.z = v.x, v.y, v.z; return t end },
		Quaternion = { identity = function() return {} end, look = function() return {} end },
		Color = function(a, r, g, b) return { a, r, g, b } end,
		Unit = { alive = function(u) return u ~= nil and u.alive ~= false end, world_position = function(u) return u.pos end },
		EntityAux = {
			state = function(u, c) return c == "health" and u.hs or {} end,
			queue_command_master = function(u, c, cmd, arg)
				if c == "health" and cmd == "set_hitpoints" then boss_spawned_hp = arg end
			end,
		},
		World = { physics_world = function() return {} end },
		PhysicsWorld = { immediate_raycast = function() return false end }, -- 全部没打到实地
		SpatialSpawnUtlity = { generate_points_in_donut = function() return {} end },
		LoadoutSettings = {
			get_item_id_by_name = function(_, n) return n == "stratagem_resupply" and 5 or 0 end,
		},
		GameSettings = { get_main_pad_number = function() return 0 end },
		BossUtility = { get_boss_name = function() return "攻城机甲" end },
		CustomModifiersMod = nil,
		StateGame = {},
		WorldManager = {},
	}, { __index = _G })

	local chunk = assert(loadfile("mod/src/hellbox_play.lua"))
	setfenv(chunk, env)
	chunk()
	local HP = env.HellBoxPlay

	-- 1) spawn_custom_drop 坑地拦截（z = -0.5 <= GROUND_MIN 且无实地 -> 返回 false 不落入深坑）
	local fake_st = {
		is_server = true,
		world_proxy = { get_world = function() return {} end },
		entity_spawner = { spawn_entity = function(_, ...) dropped_beacons[#dropped_beacons + 1] = { ... }; return {} end },
	}
	local ok_pit = HP.spawn_custom_drop(fake_st, "stratagem_resupply", { x = 10, y = 10, z = -0.5 })
	check(ok_pit == false and #dropped_beacons == 0, "T1.2 spawn_custom_drop rejects pit pos z=-0.5 when no solid ground found")

	-- 2) Boss HUD 名字严格居中于血条正上方（1280 宽设计分辨率，ui_scale=1.5，文字像素宽=180 -> half_w = 90/1.5 = 60 -> x = 640 - 60 = 580）
	local hud_plugin = nil
	local boss_u = { alive = true, pos = { x = 0, y = 0, z = 0 }, hs = { is_dead = false, hitpoints = 3000, max_hitpoints = 3000 } }
	local fake_boss_st = {
		is_server = false,
		generated_level = { _hb_boss_invasion = true, enemy = "cyborgs", seed = 77 },
		entity_manager = {
			get_slave_entities = function(_, comp)
				if comp == "enemy" then
					return { [boss_u] = { settings = { enemy_info = { enemy_type = "cyborg_boss" } } } }
				end
				return {}
			end,
		},
		hud = {
			register_plugin = function(_, fn) hud_plugin = fn; return 1 end,
			draw_health_bar = function(_, dt, gui, ust, hs, pos) drawn_boss_bars[#drawn_boss_bars + 1] = pos end,
		},
	}
	HP.boss_update(fake_boss_st, 0.05)
	check(type(hud_plugin) == "function", "T4.2a boss_update registers HUD plugin")
	check(approx(HP.boss.hp_mult, 0.3), "T4.2b HellBoxPlay boss_update default hp_mult is 0.3 (30% vanilla HP), got " .. tostring(HP.boss and HP.boss.hp_mult))
	local fake_hd_gui = {
		design_resolution = { width = 1280, height = 720 },
		ui_scale = 1.5,
		ui_scale_user = 1.0,
		move = function() end,
		set_ignore_position_scale = function() end,
		set_current_font = function() end,
		get_text_extents = function(_, txt) return 180, 20 end,
		text = function(_, txt, pos) drawn_boss_texts[#drawn_boss_texts + 1] = { txt = txt, x = pos.x, y = pos.y } end,
	}
	hud_plugin(fake_hd_gui, 0.016)
	check(#drawn_boss_texts == 1 and #drawn_boss_bars == 1, "T4.2c boss HUD drew 1 name & 1 bar")
	check(approx(drawn_boss_texts[1].x, 580.0, 0.1) and approx(drawn_boss_bars[1].x, 640.0, 0.1),
		"T4.2d boss name centered at 640 - (180*0.5)/1.5 = 580 (NOT 530), got x=" .. tostring(drawn_boss_texts[1] and drawn_boss_texts[1].x))

	-- 3) Tab 右上角任务列表下方 Boss 入侵计数行（对齐原版杀怪 180 样式、满计数刷 Boss 后立刻刷新归零、多行任务自动顺延、客机同步与开关隐藏）
	env._G = env
	env.Boot = {
		language = "chs",
		state_machine = {
			current_state_name = "game",
			state = fake_boss_st,
		},
	}
	env.Tweener = { smootherstep_x3 = function(x) return x end }
	env.Vector2Aux = { unbox = function(v) return v end }
	env.Vector3Aux.unbox = function(v) return v end
	env.FontSettings = { fonts = { body = { font_size = 20 } } }
	env.LocalizationManager = {
		string = function(_, k)
			if k == "obj_long" then return "LONGLONGLONGLONGLONGLONG" end
			return "SHORT"
		end,
	}
	env.HudSettings = {
		settings = {
			objective_list = {
				margin = { x = -92, y = -70, z = 0 },
				spacing = 32,
				checkbox_icon = { position = { x = -270, y = -2, z = 1 }, size = { x = 16, y = 16 } },
				objective_icon = { position = { x = -310, y = -10, z = 1 }, size = { x = 32, y = 32 } },
				objective_name_text = { position = { x = -250, y = 0, z = 1 } },
				objectives_completed_text = { position = { x = 0, y = 0, z = 1 } },
			},
		},
	}
	local mm_calls = 0
	local fake_mm_cls = {
		draw_objective_list = function(self, gui, dt)
			mm_calls = mm_calls + 1
		end,
	}
	HP.wrap_boss_objective_list(fake_mm_cls)

	-- 模拟房主：2 条任务（第 1 条单行，第 2 条换行高度 40 => extra_h = 20 => 总 y_off = -(32 + 52) = -84）
	local fake_mm = {
		display_objectives = true,
		display_objectives_timer = 2.0,
		objectives_list_hidden_amount = 0,
		objectives_done_info = {},
		extraction_done = false,
		mission_seed = 77,
		objectives = {
			{ name = "obj_short", params = { 1, 3 } },
			{ name = "obj_long", params = { 0, 1 } },
		},
	}
	local obj_texts, obj_imgs = {}, {}
	local obj_gui = {
		design_resolution = { width = 1280, height = 720 },
		ui_scale_user = 1.0,
		move = function() end,
		set_ignore_position_scale = function() end,
		set_ignore_size_scale = function() end,
		set_current_font = function() end,
		get_text_extents = function(_, s)
			if s == "LONGLONGLONGLONGLONGLONG" then return 300, 20 end
			return #tostring(s) * 8, 20
		end,
		get_text_box_height = function(_, s, w)
			return (s == "LONGLONGLONGLONGLONGLONG") and 40 or 20
		end,
		text = function(_, txt, pos, col)
			obj_texts[#obj_texts + 1] = { txt = txt, x = pos.x, y = pos.y, col = col }
		end,
		image = function(_, mat, pos, sz, col)
			obj_imgs[#obj_imgs + 1] = { mat = mat, x = pos.x, y = pos.y, sz = sz, col = col }
		end,
	}

	-- 房主激活态：kills = 137 / 200
	HP.boss.active_host = true
	HP.boss.kills = 137
	HP.boss.next_kill = 200
	HP.boss.kill_step = 200
	HP.boss.pending = 0
	HP.boss.spawned = 0
	HP.boss.on_demand_only = false
	check(HP.boss_hud_encode() == "k:137:200:0", "T4.3a boss_hud_encode returns k:137:200:0, got " .. tostring(HP.boss_hud_encode()))
	fake_mm_cls.draw_objective_list(fake_mm, obj_gui, 0.016)
	check(mm_calls == 1 and #obj_texts == 2 and #obj_imgs == 2, "T4.3b draw_objective_list draws title, right count, checkbox & boss icon")
	check(obj_texts[1].txt == "Boss入侵" and approx(obj_texts[1].x, -250) and approx(obj_texts[1].y, -84),
		"T4.3c title aligned below 2 objectives (incl. wrapped row) at (-250, -84), got (" .. tostring(obj_texts[1] and obj_texts[1].x) .. "," .. tostring(obj_texts[1] and obj_texts[1].y) .. ")")
	local expect_w = #"137/200" * 8
	check(obj_texts[2].txt == "137/200" and approx(obj_texts[2].x, -expect_w) and approx(obj_texts[2].y, -84),
		"T4.3d right-aligned count 137/200 at (-w, -84), got " .. tostring(obj_texts[2] and obj_texts[2].txt) .. " x=" .. tostring(obj_texts[2] and obj_texts[2].x))
	check(obj_imgs[1].mat == "checkbox_01" and approx(obj_imgs[1].y, -86)
		and obj_imgs[2].mat == "icon_map_objective_boss_01" and approx(obj_imgs[2].y, -94),
		"T4.3e checkbox_01 and icon_map_objective_boss_01 aligned at vanilla offsets")

	-- 击杀满 200：触发 pending 且 next_kill 跳到 400 -> 计数立刻刷新归零为 0/200，再杀 15 只显示 15/200
	for k = 138, 200 do
		HP.boss_record_kill(HP.boss, { id = k })
	end
	check(HP.boss.pending == 1 and HP.boss.next_kill == 400 and HP.boss_hud_encode() == "k:0:200:0",
		"T4.3f hitting 200 kills queues Boss and immediately resets HUD counter to 0/200, got " .. tostring(HP.boss_hud_encode()))
	for k = 201, 215 do
		HP.boss_record_kill(HP.boss, { id = k })
	end
	check(HP.boss_hud_encode() == "k:15:200:0", "T4.3g subsequent kills advance fresh cycle to 15/200, got " .. tostring(HP.boss_hud_encode()))

	-- 定时模式 & Boss 连战模式 & 英文客户端
	HP.boss.trigger = "timer"
	HP.boss.interval = 180
	HP.boss.timer_acc = 45.8
	HP.boss.pending = 0
	env.Boot.language = "en"
	obj_texts, obj_imgs = {}, {}
	fake_mm_cls.draw_objective_list(fake_mm, obj_gui, 0.016)
	check(obj_texts[1].txt == "Boss Invasion" and obj_texts[2].txt == "45/180s",
		"T4.3h timer mode & English client renders 'Boss Invasion' + '45/180s', got " .. tostring(obj_texts[1] and obj_texts[1].txt) .. " / " .. tostring(obj_texts[2] and obj_texts[2].txt))

	-- 客机模式：active_host=false 读取 host_boss_hud
	HP.boss.active_host = false
	HP.host_boss_hud = "k:88:200:1"
	env.Boot.language = "chs"
	obj_texts, obj_imgs = {}, {}
	fake_mm_cls.draw_objective_list(fake_mm, obj_gui, 0.016)
	check(#obj_texts == 2 and obj_texts[1].txt == "Boss入侵" and obj_texts[2].txt == "88/200",
		"T4.3i guest mirrors host Boss Invasion counter 88/200")

	-- on_demand_only（仅 ECA 规则加载）或关闭 Tab 时不绘制
	HP.boss.active_host = true
	HP.boss.on_demand_only = true
	HP.host_boss_hud = nil
	obj_texts, obj_imgs = {}, {}
	fake_mm_cls.draw_objective_list(fake_mm, obj_gui, 0.016)
	check(#obj_texts == 0 and #obj_imgs == 0, "T4.3j on_demand_only does NOT draw Boss Invasion counter row")
end

print(string.format("AGENT1_REGRESSION_CHECK: PASS=%d FAIL=%d", PASS, FAIL))
if FAIL > 0 then os.exit(1) end
