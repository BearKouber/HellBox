-- 「超级地球支援」随机掉落实地检测离线检查（2026-11-29）。
-- 用法：luajit tools/play_drop_check.lua [hellbox_play.lua]
-- 在假环境（setfenv，不读写 AppData 文件）中加载 mod/src/hellbox_play.lua，通过 HellBoxPlay.drop_ground /
-- HellBoxPlay.drop_update 验证：
--   1. SpatialSpawnUtlity.generate_points_in_donut 参数为 (玩家位置, 4, 10, 360, 单位四元数, 8, 1, world)
--   2. PhysicsWorld.immediate_raycast 参数为 (pw, Vector3(x, y, 100), Vector3(0, 0, -1), 500, "closest", "collision_filter", "spawn_check")
--   3. 8 个候选点里前几个是坑(-3.9)/岩浆(-1)/图外(miss)/石头顶(3)，后面有实地(0.1)：落在第一个实地点，高度 = 地面 + 0.5
--   4. 高度边界：-0.2 和 1 不合格，-0.19 和 0.99 合格
--   5. 8 个点都不合格：这次不落、drop_timer = 1、drop_no_ground + 1；1 秒后地形变实地：落了，等待时间照原来（打击类 15 + 呼叫时间，其余 20）
--   6. 射线抛错：当不合格处理，不崩
--   7. 日志节流：同一关连续 45 次找不到实地，只在第 1、20、40 次记日志（共 3 条）；换新关卡后重置计数并再次在第 1 次记日志
local path = arg[1] or "mod/src/hellbox_play.lua"
local pass, fail = 0, 0

local function check(cond, msg)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. msg)
	end
end

local function near(a, b, eps)
	return math.abs(a - b) <= (eps or 1e-6)
end

local function V3(x, y, z)
	return { x = x, y = y, z = z or 0 }
end

local IDENTITY_QUAT = { tag = "identity_quat" }
local FAKE_WORLD = { tag = "fake_world" }
local FAKE_PW = { tag = "fake_pw" }
local PLAYER_POS = V3(12, -8, 0.2)

-- 按 x 坐标查地形：{ hit = bool, z = number, boom = bool }
local terrain = {}
local ray_calls = {}
local donut_calls = {}
local donut_points = {}
local spawns = {}
local logs = {}
local physics_world_calls = {}

local STRATAGEMS = {
	stratagem_airstrike = { id = 101, stratagem_type = "offensive", activation_time = 3 },
	stratagem_fast_strike = { id = 102, stratagem_type = "offensive", activation_time = 1 },
	stratagem_ammo = { id = 201, stratagem_type = "supply", activation_time = 4 },
}

local env = setmetatable({
	io = {
		open = function()
			return nil
		end,
	},
	os = {
		getenv = function()
			return nil
		end,
		rename = function()
			return false
		end,
		remove = function()
			return false
		end,
	},
	HellBoxLog = function(tag, msg)
		logs[#logs + 1] = { tag = tag, msg = msg }
	end,
	Application = {
		time_since_launch = function()
			return 0
		end,
	},
	Vector3 = V3,
	Vector3Aux = {
		box = function(t, v)
			t.x, t.y, t.z = v.x, v.y, v.z
			return t
		end,
	},
	Quaternion = {
		identity = function()
			return IDENTITY_QUAT
		end,
	},
	Unit = {
		alive = function(u)
			return u ~= nil and u.alive ~= false
		end,
		world_position = function(u, node)
			return u.pos
		end,
	},
	EntityAux = {
		state = function(u, comp)
			if comp == "health" then
				return { is_dead = false }
			end
			return {}
		end,
		queue_command_master = function() end,
	},
	World = {
		physics_world = function(w)
			physics_world_calls[#physics_world_calls + 1] = w
			return FAKE_PW
		end,
	},
	PhysicsWorld = {
		immediate_raycast = function(pw, from, dir, len, mode, k, filter)
			ray_calls[#ray_calls + 1] = {
				pw = pw,
				from = from,
				dir = dir,
				len = len,
				mode = mode,
				k = k,
				filter = filter,
			}
			local entry = terrain[from.x]

			if entry and entry.boom then
				error("raycast_exploded")
			end

			if entry and entry.hit then
				return true, V3(from.x, from.y, entry.z), 100 - entry.z, V3(0, 0, 1), {}
			end

			return false, nil, nil, nil, nil
		end,
	},
	SpatialSpawnUtlity = {
		generate_points_in_donut = function(pos, r_in, r_out, angle, quat, count, margin, world)
			donut_calls[#donut_calls + 1] = {
				pos = pos,
				r_in = r_in,
				r_out = r_out,
				angle = angle,
				quat = quat,
				count = count,
				margin = margin,
				world = world,
			}
			return donut_points
		end,
	},
	LoadoutSettings = {
		get_item = function(cat, name)
			return STRATAGEMS[name]
		end,
		get_item_id_by_name = function(cat, name)
			return STRATAGEMS[name] and STRATAGEMS[name].id or 0
		end,
	},
	GameSettings = {
		get_main_pad_number = function()
			return 0
		end,
	},
	UserManager = {
		get_user_id = function()
			return 1
		end,
	},
	SaveManager = {
		user_get = function()
			return {}
		end,
	},
	WorldManager = nil,
}, { __index = _G })
env._G = env

local fh = assert(io.open(path, "rb"))
local src = fh:read("*a")
fh:close()

local chunk = assert(loadstring(src, "hellbox_play"))
setfenv(chunk, env)
check(pcall(chunk), "hellbox_play 加载成功")

local G = env.HellBoxPlay
check(type(G) == "table" and type(G.drop_update) == "function" and type(G.drop_ground) == "function",
	"HellBoxPlay.drop_update 与 drop_ground 已暴露")

local function make_state()
	local avatar = { alive = true, pos = PLAYER_POS }

	return {
		is_server = true,
		provinggrounds_seed = nil,
		players = {
			{
				player_go = {
					exists = function() return true end,
					get = function(_, k)
						if k == "avatar_unit" then
							return avatar
						end
					end,
				},
			},
		},
		world_proxy = {
			get_world = function()
				return FAKE_WORLD
			end,
		},
		entity_spawner = {
			spawn_entity = function(_, unit_path, pos, rot, owner, data)
				spawns[#spawns + 1] = {
					unit_path = unit_path,
					pos = pos,
					rot = rot,
					owner = owner,
					data = data,
				}
				return { alive = true }
			end,
		},
	}
end

local function set_drop_cfg(drop_list)
	G.frozen = nil
	G.eff = nil
	G.off = false
	G.cfg = {
		custom = true,
		events = { drop = true },
		drop_list = drop_list,
	}
end

-- 1. 地形表与 drop_ground 边界 + 射线参数 + 抛错保护
terrain = {
	[1] = { hit = true, z = 0.1 },     -- 实地
	[2] = { hit = true, z = -3.9 },    -- 坑底
	[3] = { hit = true, z = -1.0 },    -- 岩浆
	[4] = { hit = false },             -- 图外打不到
	[5] = { hit = true, z = 3.0 },     -- 石头顶
	[6] = { hit = true, z = -0.2 },    -- 下边界（不合格）
	[7] = { hit = true, z = 1.0 },     -- 上边界（不合格）
	[8] = { hit = true, z = -0.19 },   -- 下边界内（合格）
	[9] = { hit = true, z = 0.99 },    -- 上边界内（合格）
	[10] = { boom = true },            -- 射线抛错
	[11] = { hit = true, z = 0.4 },    -- 第二个实地点
}

ray_calls = {}
check(near(G.drop_ground(FAKE_PW, V3(1, 5, 0)), 0.1), "实地 0.1 合格")
check(#ray_calls == 1, "drop_ground 调了一次 immediate_raycast")
do
	local c = ray_calls[1]

	check(c.pw == FAKE_PW, "射线传入 physics_world")
	check(c.from.x == 1 and c.from.y == 5 and c.from.z == 100, "射线起点为 (x, y, 100)")
	check(c.dir.x == 0 and c.dir.y == 0 and c.dir.z == -1, "射线方向为 (0, 0, -1)")
	check(c.len == 500, "射线长度为 500")
	check(c.mode == "closest" and c.k == "collision_filter" and c.filter == "spawn_check",
		'射线模式与过滤为 "closest", "collision_filter", "spawn_check"')
end

check(G.drop_ground(FAKE_PW, V3(2, 0, 0)) == nil, "坑底 -3.9 不合格")
check(G.drop_ground(FAKE_PW, V3(3, 0, 0)) == nil, "岩浆 -1 不合格")
check(G.drop_ground(FAKE_PW, V3(4, 0, 0)) == nil, "图外打不到 不合格")
check(G.drop_ground(FAKE_PW, V3(5, 0, 0)) == nil, "石头顶 3 不合格")
check(G.drop_ground(FAKE_PW, V3(6, 0, 0)) == nil, "边界 -0.2 不合格")
check(G.drop_ground(FAKE_PW, V3(7, 0, 0)) == nil, "边界 1 不合格")
check(near(G.drop_ground(FAKE_PW, V3(8, 0, 0)), -0.19), "边界内 -0.19 合格")
check(near(G.drop_ground(FAKE_PW, V3(9, 0, 0)), 0.99), "边界内 0.99 合格")
check(G.drop_ground(FAKE_PW, V3(10, 0, 0)) == nil, "射线抛错返回 nil 不崩")

-- 2. 8 个点前几个是坑/岩浆/图外/石头顶/抛错，后面有两个实地：落在第一个实地点，高度 = 地面 + 0.5
do
	local state = make_state()

	set_drop_cfg({ "stratagem_airstrike" })
	donut_calls, ray_calls, spawns, logs, physics_world_calls = {}, {}, {}, {}, {}
	donut_points = {
		V3(2, 1, 0),   -- 坑 -3.9
		V3(3, 2, 0),   -- 岩浆 -1
		V3(4, 3, 0),   -- 图外 miss
		V3(5, 4, 0),   -- 石头顶 3
		V3(10, 5, 0),  -- 射线抛错
		V3(1, 6, 0),   -- 第一个实地 0.1
		V3(11, 7, 0),  -- 第二个实地 0.4（不应再用到）
		V3(8, 8, 0),   -- 合格点（不应再用到）
	}

	G.drop_update(state, 15) -- 首次初始化 15 秒并一次减到 0，立刻触发掉落

	check(#donut_calls == 1, "调用了一次 generate_points_in_donut")
	do
		local d = donut_calls[1]

		check(d.pos == PLAYER_POS and d.r_in == 4 and d.r_out == 10 and d.angle == 360
			and d.quat == IDENTITY_QUAT and d.count == 8 and d.margin == 1 and d.world == FAKE_WORLD,
			"generate_points_in_donut 参数为 (玩家位置, 4, 10, 360, 单位四元数, 8, 1, world)")
	end

	check(#physics_world_calls == 1 and physics_world_calls[1] == FAKE_WORLD, "World.physics_world 使用当前 world")
	check(#ray_calls == 6, "找到第 6 个点是实地后立刻停止检测（共 6 次射线）")
	check(#spawns == 1, "成功生成 1 个掉落信标")
	check(spawns[1].unit_path == "gameobjects/flare_01", "生成单位为 flare_01")
	check(spawns[1].pos.x == 1 and spawns[1].pos.y == 6 and near(spawns[1].pos.z, 0.6),
		"落在第一个实地点 (1, 6)，高度 = 0.1 + 0.5 = 0.6")
	check(G.drop_timer == 18, "打击类（呼叫 3 秒）等待时间为 15 + 3 = 18")
	check(spawns[1].data.extra_activation_time == 0, "呼叫 3 秒不加 extra_activation_time")
	check(#logs == 0, "成功落下不打失败日志")
end

-- 3. 8 个点都不合格 -> 不落、drop_timer=1、drop_no_ground+1；1 秒后变实地 -> 落下且等待时间照旧（打击类 + 非打击类）
do
	local state = make_state()

	set_drop_cfg({ "stratagem_fast_strike" })
	spawns, logs = {}, {}
	donut_points = {
		V3(2, 0, 0), V3(3, 0, 0), V3(4, 0, 0), V3(5, 0, 0),
		V3(6, 0, 0), V3(7, 0, 0), V3(10, 0, 0), V3(2, 1, 0),
	}

	G.drop_update(state, 15)

	check(#spawns == 0, "8 个点都不合格时不落")
	check(G.drop_timer == 1, "找不到实地时 drop_timer 保持 1")
	check(G.drop_no_ground == 1, "找不到实地时 drop_no_ground 加 1（=1）")
	check(#logs == 1 and logs[1].msg:find("8", 1, true) ~= nil, "每关第 1 次找不到实地记 1 条日志且写清 8 个点")

	-- 0.5 秒还没到 1 秒，不尝试
	G.drop_update(state, 0.5)
	check(#spawns == 0 and near(G.drop_timer, 0.5), "0.5 秒后还在等待，不提前落")

	-- 再过 0.5 秒（累计 1 秒）地形变成实地
	donut_points = {
		V3(4, 0, 0), V3(8, 9, 0), V3(2, 0, 0), V3(2, 0, 0),
		V3(2, 0, 0), V3(2, 0, 0), V3(2, 0, 0), V3(2, 0, 0),
	}
	G.drop_update(state, 0.5)

	check(#spawns == 1, "1 秒后地形变实地，成功落下")
	check(spawns[1].pos.x == 8 and spawns[1].pos.y == 9 and near(spawns[1].pos.z, 0.31),
		"落点高度 = -0.19 + 0.5 = 0.31")
	check(G.drop_timer == 16, "快速打击类（呼叫 1 秒）等待时间为 15 + 1 = 16")
	check(spawns[1].data.extra_activation_time == 2, "呼叫时间 < 2 秒的打击类 extra_activation_time = 2")

	-- 支援/非打击类：等待时间 20，extra_activation_time = 0
	local state2 = make_state()

	set_drop_cfg({ "stratagem_ammo" })
	spawns = {}
	donut_points = {
		V3(9, -3, 0), V3(2, 0, 0), V3(2, 0, 0), V3(2, 0, 0),
		V3(2, 0, 0), V3(2, 0, 0), V3(2, 0, 0), V3(2, 0, 0),
	}
	G.drop_update(state2, 15)

	check(#spawns == 1, "支援类成功落下")
	check(spawns[1].pos.x == 9 and spawns[1].pos.y == -3 and near(spawns[1].pos.z, 1.49),
		"支援类落点高度 = 0.99 + 0.5 = 1.49")
	check(G.drop_timer == 20 and spawns[1].data.extra_activation_time == 0, "非打击类等待时间 20 且 extra = 0")
end

-- 4. 日志节流：连续 45 次都没实地，只在第 1、20、40 次记日志（共 3 条）；换新关后重置并再记第 1 次
do
	local state = make_state()

	set_drop_cfg({ "stratagem_ammo" })
	spawns, logs = {}, {}
	donut_points = {
		V3(2, 0, 0), V3(3, 0, 0), V3(4, 0, 0), V3(5, 0, 0),
		V3(6, 0, 0), V3(7, 0, 0), V3(4, 1, 0), V3(5, 1, 0),
	}

	local logged_at = {}

	for attempt = 1, 45 do
		local before = #logs

		G.drop_update(state, attempt == 1 and 15 or 1)

		if #logs > before then
			logged_at[#logged_at + 1] = attempt
		end
	end

	check(#spawns == 0, "连续 45 次无实地均未落下")
	check(G.drop_no_ground == 45, "连续 45 次后 drop_no_ground = 45")
	check(#logs == 3, "连续 45 次无实地共记 3 条日志（实际 " .. #logs .. "）")
	check(table.concat(logged_at, ",") == "1,20,40",
		"日志只在第 1、20、40 次触发（实际 " .. table.concat(logged_at, ",") .. "）")

	-- 换新关卡：drop_no_ground 重置，新关第 1 次再次记日志
	local next_state = make_state()

	G.drop_update(next_state, 15)
	check(G.drop_no_ground == 1, "换新关卡后 drop_no_ground 重置为 1")
	check(#logs == 4, "新关卡第 1 次找不到实地再记 1 条日志")
end

-- 5. 回放鬼城按录像本身显示（不受本地鬼城设置影响；录像带 is_hb_ghost 则按录像开鬼城）
do
	local gl_normal = { time_of_day = "day", world_proxy = {} }
	local gl_pg = { time_of_day = "day", world_proxy = {}, provinggrounds_params = { sub_modifier = "emp" } }

	-- 本地开鬼城 + 正常游戏：ghost_on 与 will_ghost 为真，试炼场为假
	env.HellBoxNetPlayState = nil
	G.off = false
	G.frozen = nil
	G.eff = nil
	G.cfg = { custom = true, cond = "", events = { drop = true }, env = "ghost_town", drop_list = { "stratagem_ammo" } }

	check(G.ghost_on(gl_normal) == true, "正常游戏本地开鬼城 -> ghost_on=true")
	check(G.will_ghost({}) == true, "正常游戏本地开鬼城 -> will_ghost=true")
	check(G.will_ghost({ provinggrounds_seed = 12345 }) == false, "原版试炼场 -> will_ghost=false")
	check(G.ghost_on(gl_pg) == false, "原版试炼场 -> ghost_on=false")

	-- 本地开鬼城 + 回放普通/旧录像（is_hb_ghost=false）：不套本地鬼城，也不走本地事件
	env.HellBoxNetPlayState = { active = true, nrec = { header = { is_hb_ghost = false } } }
	check(G.ghost_on(gl_normal) == false, "回放普通录像（本地开鬼城）-> ghost_on=false")
	check(G.will_ghost({}) == false, "回放期间 -> will_ghost=false")
	check(G.self_on("marksman") == false, "回放期间不吃本地玩法事件")

	-- 本地关鬼城 + 回放 HellBox 鬼城录像（is_hb_ghost=true）：按录像开鬼城，不吃本地事件
	G.cfg = { custom = true, cond = "", events = { marksman = true }, env = "", drop_list = {} }
	env.HellBoxNetPlayState = { active = true, nrec = { header = { is_hb_ghost = true } } }
	check(G.ghost_on(gl_normal) == true, "回放 HellBox 鬼城录像（本地关鬼城）-> ghost_on=true")
	check(G.ghost_on(gl_pg) == false, "回放试炼场 -> ghost_on=false（交由原版）")
	check(G.self_on("marksman") == false, "回放 HellBox 鬼城录像不带本地事件")

	-- HellBox 关闭（G.off=true）：即使录像带 is_hb_ghost 也不套 HellBox 鬼城
	G.off = true
	check(G.ghost_on(gl_normal) == false, "HellBox 关闭时回放 -> ghost_on=false")

	-- 退出回放后恢复正常
	G.off = false
	env.HellBoxNetPlayState = { active = false, nrec = nil }
	G.cfg = { custom = true, cond = "", events = {}, env = "ghost_town", drop_list = {} }
	check(G.ghost_on(gl_normal) == true, "退出回放后恢复本地鬼城 -> ghost_on=true")
end

-- 11. NUX-223 地狱火炸弹对 Boss 伤害适配（方案 A：无视护甲/护盾，max(25000, Boss最大血量 × 25%)，按 (hellbomb, boss) 去重）
do
	local orig_ea_has = env.EntityAux.has_component
	local orig_ea_state = env.EntityAux.state
	local orig_lsm = env.LuaSettingsManager

	local hb1 = { alive = true, kind = "hellbomb" }
	local hb2 = { alive = true, kind = "hellbomb" }
	local hb3 = { alive = true, kind = "hellbomb" }
	local rocket = { alive = true, kind = "rocket" }
	local boss_full = { alive = true, kind = "enemy", enemy_type = "bug_boss", max_hp = 250000 }
	local boss_03 = { alive = true, kind = "enemy", enemy_type = "cyborg_boss", max_hp = 90000 }
	local boss_3x = { alive = true, kind = "enemy", enemy_type = "cyborg_boss", max_hp = 900000 }
	local tank = { alive = true, kind = "enemy", enemy_type = "bug_tank_heavy", max_hp = 3200 }

	env.EntityAux.has_component = function(u, comp)
		if comp == "hellbomb" then return u.kind == "hellbomb" end
		if comp == "enemy" then return u.kind == "enemy" end
		return false
	end
	env.EntityAux.state = function(u, comp)
		if comp == "health" then return { is_dead = false, max_hitpoints = u.max_hp } end
		return {}
	end
	env.LuaSettingsManager = {
		get_settings_by_unit = function(self, u)
			if u.enemy_type then return { enemy_info = { enemy_type = u.enemy_type } } end
			return nil
		end,
	}

	local got = nil
	local hc = {
		trigger_event = function() end,
		command_master = function(self, unit, ctx, cmd, data, a6)
			got = data
		end,
	}
	G.off = false
	G.boss_reset()
	G.wrap_boss_kills(hc)

	-- 11a: 原版满血虫王 (250,000 HP) -> 25% = 62,500，无视护甲与护盾，且不改写原输入表
	local d_full = { power = 4000, attacker_unit = hb1, ignore_armor = false, ignore_shields = false }
	hc:command_master(boss_full, { state = { max_hitpoints = 250000 } }, "do_damage", d_full)
	check(got ~= nil and got.power == 62500, "满血虫王地狱火伤害应为 62500，实际 " .. tostring(got and got.power))
	check(got.ignore_armor == true and got.ignore_shields == true, "地狱火打 Boss 必须无视护甲与护盾")
	check(d_full.power == 4000 and d_full.ignore_armor == false, "不得原地污染调用方 data 表")

	-- 11b: 同一颗地狱火二次命中同一 Boss（去重保护）-> 不重复放大
	got = nil
	hc:command_master(boss_full, { state = { max_hitpoints = 250000 } }, "do_damage", { power = 4000, attacker_unit = hb1, ignore_armor = false })
	check(got ~= nil and got.power == 4000 and got.ignore_armor == false, "同一颗地狱火不可对同一 Boss 重复放大")

	-- 11c: 0.3x 入侵生化 Boss (90,000 HP，25%=22,500 < 保底) -> 触发 25,000 保底
	got = nil
	hc:command_master(boss_03, { state = { max_hitpoints = 300000 } }, "do_damage", { power = 4000, attacker_unit = hb2, ignore_armor = false })
	check(got ~= nil and got.power == 25000 and got.ignore_armor == true, "0.3x 生化 Boss 应吃 25000 保底（按 slave max_hitpoints=90000 算），实际 " .. tostring(got and got.power))

	-- 11d: 3.0x 血牛 Boss (900,000 HP) -> 25% = 225,000
	got = nil
	hc:command_master(boss_3x, { state = { max_hitpoints = 900000 } }, "do_damage", { power = 4000, attacker_unit = hb3, ignore_armor = false })
	check(got ~= nil and got.power == 225000, "3.0x Boss 应吃 225000（25%），实际 " .. tostring(got and got.power))

	-- 11e: 地狱火 500 威力外围冲击波不触发放大
	got = nil
	hc:command_master(boss_full, { state = { max_hitpoints = 250000 } }, "do_damage", { power = 500, attacker_unit = hb2, ignore_armor = false })
	check(got ~= nil and got.power == 500, "地狱火外围 500 冲击波不应被放大")

	-- 11f: 普通重甲坦克吃原版 4000（绝不放大）
	got = nil
	hc:command_master(tank, { state = { max_hitpoints = 3200 } }, "do_damage", { power = 4000, attacker_unit = hb1, ignore_armor = false })
	check(got ~= nil and got.power == 4000 and got.ignore_armor == false, "普通重甲怪吃地狱火保持原版 4000")

	-- 11g: 非地狱火攻击源（如 RL-112 火箭 3000）打 Boss 保持原版 3000
	got = nil
	hc:command_master(boss_full, { state = { max_hitpoints = 250000 } }, "do_damage", { power = 3000, attacker_unit = rocket, ignore_armor = false })
	check(got ~= nil and got.power == 3000 and got.ignore_armor == false, "普通反坦克武器打 Boss 不受影响")

	-- 11h: 房间门关闭（G.off=true）保持原版 4000
	G.off = true
	got = nil
	hc:command_master(boss_full, { state = { max_hitpoints = 250000 } }, "do_damage", { power = 4000, attacker_unit = hb3, ignore_armor = false })
	check(got ~= nil and got.power == 4000, "G.off=true 时必须保持原版 4000")

	G.off = false
	G.boss_reset()
	env.EntityAux.has_component = orig_ea_has
	env.EntityAux.state = orig_ea_state
	env.LuaSettingsManager = orig_lsm
end

print(string.format("PASS=%d FAIL=%d", pass, fail))
os.exit(fail == 0 and 0 or 1)
