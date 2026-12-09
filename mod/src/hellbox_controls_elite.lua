-- HellBox 控件游戏侧敌军成长、精英变体、头目光环与三族招牌兵种 K17 / K18（hellbox_controls_elite.lua，2026-12-05 批次 5 D/E 部分）
-- 共用全局 HellBoxControls 表：
-- 1) 5.1 老毛病修复：房主通过统一死亡事件对客机负责的怪（info.owned == false）补做 404 尸爆 / 合体自爆 / 405 死亡分裂 / 杀重甲掉落（房主自己的怪照旧走 custom_modifiers，不重复）；
-- 2) K17 全部 9 个元素（E108～E116）；
-- 3) K18 全部 7 个元素（E117～E123）：
--    - E117 冲锋怪强化（bug_tank / bug_tank_heavy / cyborg_dog 冲锋冷却与时长表层，坦克虫/巨兽撞障 0.1s，猎犬挂 CyborgDogStateRush.update 拦截撞障自晕并干净切 Attack，绝不置 nil）；
--    - E118 穿刺虫（bug_impaler 表层 burrow_num_tentacles 3～8 + burrow_cooldown，已核实触手为 enemy_dummy 不占 MAX_NUM_ALLOWED_ENEMIES 且三处回收循环均无 break）；
--    - E119 光能方尖碑（illuminate_obelisk 表层 shield_wall_max_length <= 80 符合 uint16 + shield_wall_cooldown，不依赖 L483 typo）；
--    - E120 生化人 IFV（cyborg_ifv 表层 spawn_group_cooldown + spawn_amount；挂 CyborgIfvStateConstitution 独立计时器从 j_spawner 卸兵，守同屏上限且单次瘫痪上限 = spawn_amount）；
--    - E121 光能三脚架群体瞬移（illuminate_tripod / illuminate_tripod_elite 本机主端 >15m 在最近潜兵 6～12m 地面射线取点发原版 teleport_group + 同机编队随行，补修原版 group_teleport_check_callback 漏清与 on_exit 漏恢复护盾/constant_movement/状态标记）；
--    - E122 巨型生化人弃盾前压（cyborg_hulk 表层 shield_players_within_angle = -1，实时读表，不碰 damage_zones）；
--    - E123 追踪混乱球（units 表层三颗球 homing_info 速度/加速/初速 + health_info.health，绝不碰 explosive_info；挂 IlluminateIllusionistStateShoot / IlluminateIllusionistAssassinateStateShoot.update 按原版 spawn_entity 路径 ±10° 多发 n-1 颗）。
-- 拼接进 character_state_machine：严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	if type(bus) == "table" and type(bus.on_tick) == "function" and type(C) == "table" and type(C.p) == "function" then
		HellBoxControls = C

	-- ============================================================ 运行期状态表（跨局在 reset_elite 全部清空，踩坑 #20）
	C._k17_grow_level = C._k17_grow_level or {}
	C._k17_frenzy = C._k17_frenzy or { acc = 0, rem = 0, period = 0 }
	C._k17_revenge_until = C._k17_revenge_until or {}
	C._k17_aura_covered = C._k17_aura_covered or {}
	C._k17_aura_leaders = C._k17_aura_leaders or {}
	C._k17_aura_acc = C._k17_aura_acc or 0.3
	C._k17_champ_marked = C._k17_champ_marked or {}
	C._k17_affix_marked = C._k17_affix_marked or {}
	C._k17_thorns_cd = C._k17_thorns_cd or {}
	C._elite_in_cs = C._elite_in_cs or 0
	C._k17_escort_done = C._k17_escort_done or {}
	C._k17_boss_called = C._k17_boss_called or {}
	C._k17_rt_acc = C._k17_rt_acc or 0.25
	C._k17_rt_dt = C._k17_rt_dt or 0
	C._k17_ring_acc = C._k17_ring_acc or 0.5
	C._k17_prune_acc = C._k17_prune_acc or 0
	C._k18_tripod_tp_cd = C._k18_tripod_tp_cd or {}
	C._k17_champ_loot_last_t = C._k17_champ_loot_last_t or nil
	C._k17_champ_loot_spots = C._k17_champ_loot_spots or {}

	C.K17_AURA_MAX_RINGS = 8
	C.K17_SMALL_RING_MAX = 8
	C.K17_SMALL_RING_RADIUS = 6.0 -- 对应 ENEMY_RING_SIZES 最小一档 0.75 * 8m = 6m（effects/hb_tesla_ring_075x）
	C.K17_CHAMP_LOOT_CD = 8.0 -- 野生冠军掉落独立冷却（防 IFV 密集卸兵 + 冠军叠加在同点连刷蓝色战备）
	C.K17_CHAMP_LOOT_SPOT_RADIUS = 14.0 -- 同位置去重半径（米）
	C.K17_CHAMP_LOOT_SPOT_TTL = 20.0 -- 同位置去重时长（秒）
	C.K17_BOSS_TH_HALF = { 0.50 }
	C.K17_BOSS_TH_THREE = { 0.75, 0.50, 0.25 }

	-- K18 常量（全部核实自原版 lua_src）
	C.K18_CHARGER_ENEMIES = { "bug_tank", "bug_tank_heavy", "cyborg_dog" }
	C.K18_TANK_ENEMIES = { "bug_tank", "bug_tank_heavy" }
	C.K18_TRIPOD_NAMES = {
		illuminate_tripod = true,
		illuminate_tripod_elite = true,
	}
	C.K18_HOMING_ORB_UNITS = {
		"characters/illuminate_apprentice/illuminate_apprentice_bomb",
		"characters/illuminate_illusionist/illuminate_illusionist_bomb",
		"characters/illuminate_illusionist/illuminate_councilmember_bomb",
	}

	-- ============================================================ 公共小工具
	C._k17_rand = function()
		if type(C._k17_rand_override) == "function" then
			local ok, v = pcall(C._k17_rand_override)
			if ok and type(v) == "number" then
				return v
			end
		end
		if type(C._k16_rand) == "function" then
			return C._k16_rand()
		end
		return math.random()
	end

	C._k17_color = function(a, r, g, b)
		local col_fn = rawget(_G, "Color")
		if type(col_fn) == "function" then
			local ok, col = pcall(col_fn, a, r, g, b)
			if ok and col ~= nil then return col end
		end
		return { a, r, g, b }
	end

	C._k17_pick_loot_strat = function()
		local cm = rawget(_G, "CustomModifiersMod")
		local pool = type(cm) == "table" and cm.LOOT_STRATS or nil
		if type(pool) == "table" and #pool > 0 then
			local idx = math.floor(C._k17_rand() * #pool) + 1
			if idx < 1 then idx = 1 end
			if idx > #pool then idx = #pool end
			return pool[idx]
		end
		return "stratagem_resupply"
	end

	C._k17_all_slave_enemies = function(state)
		local em = type(state) == "table" and state.entity_manager or nil
		if type(em) ~= "table" then return nil end
		if type(em.get_slave_entities) == "function" then
			local ok, res = pcall(em.get_slave_entities, em, "enemy")
			if ok and type(res) == "table" then
				return res
			end
		end
		return nil
	end

	C._k17_local_player_pos = function(state)
		local avs = C.all_alive_avatars(state)
		local fallback = nil
		for i = 1, #avs do
			local u = avs[i]
			local p = C._read_unit_pos_tbl(u)
			if p then
				if C.health_master_state(state, u) ~= nil then
					return p
				end
				if not fallback then fallback = p end
			end
		end
		return fallback
	end

	-- 规则同 E102：仅本机主端活且未倒地的怪回血，上限钳至 min(max_hitpoints, bus.hp_cap)，绝不碰 hitpoints_decay
	C._heal_enemy_master_pct = function(state, hcomp, u, pct_per_sec, step_dt)
		if not u or pct_per_sec <= 0 or step_dt <= 0 then return false end
		if not C.unit_alive(u) or not C.enemy_is_owned(state, u) then return false end
		local m_hs = C.health_master_state(state, u)
		if type(m_hs) ~= "table" then return false end
		local s_hs = C.health_slave_state(state, u)
		local cons = tonumber(m_hs.constitution) or 0
		local cur = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints)
		local max_hp = tonumber(m_hs.max_hitpoints)
		local dead_or_downed = (m_hs.is_dead == true) or (m_hs.is_downed == true)
			or (type(s_hs) == "table" and (s_hs.is_dead == true or s_hs.is_downed == true))
			or (cur == nil) or (cur <= 0) or (cur <= cons)
		if dead_or_downed or type(max_hp) ~= "number" or max_hp <= 0 then
			return false
		end
		local cap = (type(bus.hp_cap) == "function") and bus.hp_cap(u) or 32000
		local ceil_hp = math.min(max_hp, cap)
		if cur >= ceil_hp - 1e-4 then
			return false
		end
		local add = max_hp * (pct_per_sec / 100.0) * step_dt
		local new_hp = math.min(ceil_hp, cur + add)
		if new_hp <= cur + 1e-6 then
			return false
		end
		if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
			pcall(hcomp.set_protected, hcomp, m_hs, "hitpoints_real", new_hp)
		else
			m_hs.hitpoints_real = new_hp
		end
		m_hs.hitpoints = math.ceil(new_hp)
		m_hs.dirty = true
		return true
	end

	C._k17_has_enemy_corpse_binding = function()
		local cm = rawget(_G, "CustomModifiersMod")
		local binds = type(cm) == "table" and cm.bindings or nil
		if type(binds) ~= "table" or #binds == 0 then
			return false
		end
		for i = 1, #binds do
			local b = binds[i]
			if type(b) == "table" and b.effect == "corpse_boom" and (tonumber(b.val) or 0) > 0 then
				local tgt = b.target
				if tgt == "all_enemies" or tgt == "heavy_enemies" or tgt == "boss_enemies" then
					return true
				end
			end
		end
		return false
	end

	C._k17_is_local_master_player = function(state, u)
		if not u or not C.unit_alive(u) or not C.is_player(u) then
			return false
		end
		if C.health_master_state(state, u) ~= nil then
			return true
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) == "table" and type(ea.owned) == "function" then
			local ok, yes = pcall(ea.owned, u)
			if ok and yes == true then return true end
		end
		return false
	end

	-- ============================================================ E108：潜兵阵亡触发敌军永久成长
	-- 原版依据：lua__states__state_game.lua:621, 2416-2428（每台机器在 StateGame.on_player_death 自行累加 player_deaths）。
	-- 每只怪在首次见到时锁定当前 level（后续新刷怪才变强；C-0 preexisting 旧怪按首次读取时的当前 level 定级）。
	C._k17_grow_enabled = function()
		local g_hp = math.floor(C.num("k17_grow_hp", 0, 0, 30) + 0.5)
		local g_sc = math.floor(C.num("k17_grow_scale", 0, 0, 10) + 0.5)
		return g_hp > 0 or g_sc > 0
	end

	C._k17_current_grow_level = function(state)
		state = state or C.current_game_state()
		local deaths = (type(state) == "table" and tonumber(state.player_deaths)) or 0
		if not C.is_finite(deaths) or deaths < 0 then deaths = 0 end
		deaths = math.floor(deaths)
		local max_lv = math.floor(C.num("k17_grow_max", 10, 1, 15) + 0.5)
		return math.min(deaths, max_lv)
	end

	C._k17_lock_unit_grow_level = function(state, u, lvl_override)
		if not u or not C.is_enemy(u) then return 0 end
		local now = C.now_sec()
		local go_id = C.enemy_go_id(u)
		local rec = C._k17_grow_level[u]
		if type(rec) == "table" and (rec.go_id == nil or go_id == nil or rec.go_id == go_id) then
			rec.seen_t = now
			if go_id ~= nil then rec.go_id = go_id end
			local max_lv = math.floor(C.num("k17_grow_max", 10, 1, 15) + 0.5)
			return math.min(rec.lvl or 0, max_lv)
		end
		local lvl = (type(lvl_override) == "number") and lvl_override or C._k17_current_grow_level(state)
		C._k17_grow_level[u] = { lvl = lvl, go_id = go_id, seen_t = now }
		return lvl
	end

	bus.add("hp", "k17_grow_hp", function(state, unit)
		if not C.is_enemy(unit) then
			return 1.0
		end
		local g_hp = math.floor(C.num("k17_grow_hp", 0, 0, 30) + 0.5)
		if g_hp <= 0 then
			return 1.0
		end
		local lvl = C._k17_lock_unit_grow_level(state, unit)
		if lvl <= 0 then
			return 1.0
		end
		return 1.0 + lvl * (g_hp / 100.0)
	end, function()
		return math.floor(C.num("k17_grow_hp", 0, 0, 30) + 0.5) > 0
	end)

	bus.hud_add("k17_grow", 260, function(state, now)
		if not C._k17_grow_enabled() then
			return nil
		end
		local lvl = C._k17_current_grow_level(state)
		if lvl <= 0 then
			return nil
		end
		return {
			{ string.format("敌军进化 Lv.%d", lvl), C._k17_color(255, 255, 175, 85) },
		}
	end)

	-- ============================================================ E109：周期性敌军狂暴潮
	-- 本机从进关起各自计时；开始前 3 秒左下角预警「敌军狂暴潮来袭」，狂暴期间显示剩余秒数，移速贡献者仅作用于本机主端敌人。
	C.step_k17_frenzy = function(state, dt)
		local every = math.floor(C.num("k17_frenzy_every", 0, 0, 180) + 0.5)
		local fr = C._k17_frenzy
		if every <= 0 then
			fr.acc = 0
			fr.rem = 0
			fr.period = 0
			return
		end
		if every < 30 then every = 30 end
		local dur = math.floor(C.num("k17_frenzy_dur", 10, 5, 20) + 0.5)
		if fr.period ~= every then
			fr.period = every
			if fr.acc > every then fr.acc = every end
		end
		if dt <= 0 then return end
		if fr.rem > 0 then
			fr.rem = math.max(0, fr.rem - dt)
		end
		fr.acc = fr.acc + dt
		if fr.acc >= every - 1e-6 then
			fr.acc = fr.acc - every
			if fr.acc >= every then fr.acc = 0 end
			fr.rem = dur
		end
	end

	C.add_enemy_speed_contrib("k17_frenzy", function(state, unit)
		if C._k17_frenzy.rem > 0 and math.floor(C.num("k17_frenzy_every", 0, 0, 180) + 0.5) > 0 then
			return C.num("k17_frenzy_speed", 1.5, 1.2, 2.0)
		end
		return 1.0
	end, function()
		return C._k17_frenzy.rem > 0 and math.floor(C.num("k17_frenzy_every", 0, 0, 180) + 0.5) > 0
	end)

	bus.hud_add("k17_frenzy", 265, function(state, now)
		local every = math.floor(C.num("k17_frenzy_every", 0, 0, 180) + 0.5)
		if every <= 0 then
			return nil
		end
		if every < 30 then every = 30 end
		local fr = C._k17_frenzy
		if fr.rem > 0 then
			return {
				{ string.format("敌军狂暴潮  %.1fs", fr.rem), C._k17_color(255, 255, 95, 85) },
			}
		end
		local until_next = every - (fr.acc or 0)
		if until_next > 0 and until_next <= 3.0 + 1e-4 then
			return {
				{ string.format("敌军狂暴潮来袭  %.1fs", until_next), C._k17_color(255, 255, 210, 80) },
			}
		end
		return nil
	end)

	-- ============================================================ E110：同伴阵亡周围狂暴
	-- 原版依据：潜兵 health_info.authoritative = true（unknown_4d817700197e8ee5.lua:61 / unknown_581b7eef5272d442.lua:94），
	-- 潜兵扣血在挨打潜兵本人机器权威结算；各机器通过统一死亡事件各自维护一致的狂暴名单，移速与伤害各自钳 <= 2.0，重复触发只刷新时间不叠倍。
	C._k17_revenge_is_active_unit = function(u, now)
		if not u then return false end
		local rec = C._k17_revenge_until[u]
		if type(rec) ~= "table" then return false end
		local go_id = C.enemy_go_id(u)
		if rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id then
			C._k17_revenge_until[u] = nil
			return false
		end
		if now >= (rec.until_t or 0) then
			C._k17_revenge_until[u] = nil
			return false
		end
		return true
	end

	C.add_enemy_speed_contrib("k17_revenge", function(state, unit)
		local mode = tostring(C.p("k17_revenge", "off"))
		if mode ~= "any" and mode ~= "heavy" then
			return 1.0
		end
		if not C._k17_revenge_is_active_unit(unit, C.now_sec()) then
			return 1.0
		end
		local boost = math.floor(C.num("k17_revenge_boost", 50, 20, 100) + 0.5)
		return math.min(2.0, 1.0 + boost / 100.0)
	end, function()
		local mode = tostring(C.p("k17_revenge", "off"))
		return (mode == "any" or mode == "heavy") and next(C._k17_revenge_until) ~= nil
	end)

	bus.add("damage", "k17_revenge", function(state, victim, data, comp)
		if (comp ~= "health" and comp ~= "shield") or type(data) ~= "table" then
			return 1.0
		end
		if data._hb_internal or data._hb_thorns then
			return 1.0
		end
		if not victim or not C.is_player(victim) then
			return 1.0
		end
		local mode = tostring(C.p("k17_revenge", "off"))
		if mode ~= "any" and mode ~= "heavy" then
			return 1.0
		end
		local now = C.now_sec()
		local atk = data.attacker_unit
		local own = data.owner_unit
		local enraged = (atk ~= nil and C.is_enemy(atk) and C._k17_revenge_is_active_unit(atk, now))
			or (own ~= nil and C.is_enemy(own) and C._k17_revenge_is_active_unit(own, now))
		if not enraged then
			return 1.0
		end
		local boost = math.floor(C.num("k17_revenge_boost", 50, 20, 100) + 0.5)
		return math.min(2.0, 1.0 + boost / 100.0)
	end, function()
		local mode = tostring(C.p("k17_revenge", "off"))
		return (mode == "any" or mode == "heavy") and next(C._k17_revenge_until) ~= nil
	end)

	-- ============================================================ E111：头目光环（重甲 / 精英 / Boss）
	-- 注：custom_modifiers.is_heavy_enemy 的 HEAVY_ENEMY_NAMES 已包含 bug_boss / cyborg_boss / illuminate_boss，故 Boss 也带光环。
	-- 每 0.3s 各机器独立按同步敌军位置更新 covered 名单（头目自己不算；多头目重叠只算一次取最强不叠乘）；
	-- guard 走伤害总线，每台机器算出一致减伤，不会被非主端预测打死绕过。
	C.step_k17_aura_scan = function(state, dt)
		local aura = tostring(C.p("k17_aura", "off"))
		if aura ~= "guard" and aura ~= "speed" and aura ~= "regen" then
			if next(C._k17_aura_covered) ~= nil then C._k17_aura_covered = {} end
			if #C._k17_aura_leaders > 0 then C._k17_aura_leaders = {} end
			C._k17_aura_acc = 0.3
			return
		end
		C._k17_aura_acc = (C._k17_aura_acc or 0.3) + dt
		if C._k17_aura_acc < 0.3 then
			return
		end
		C._k17_aura_acc = C._k17_aura_acc - 0.3
		if C._k17_aura_acc >= 0.3 then C._k17_aura_acc = 0 end

		local slaves = C._k17_all_slave_enemies(state)
		if type(slaves) ~= "table" then
			C._k17_aura_covered = {}
			C._k17_aura_leaders = {}
			return
		end

		local rad = math.floor(C.num("k17_aura_radius", 10, 6, 16) + 0.5)
		local r2 = rad * rad
		local all_live = {}
		local leaders = {}

		for eu in pairs(slaves) do
			if eu and C.unit_alive(eu) and not C.is_unit_dead(state, eu) then
				local p = C._read_unit_pos_tbl(eu)
				if p then
					local is_h = C.is_heavy_enemy(eu)
					all_live[#all_live + 1] = { u = eu, x = p.x, y = p.y }
					if is_h then
						leaders[#leaders + 1] = { u = eu, x = p.x, y = p.y }
					end
				end
			end
		end

		local covered = {}
		if #leaders > 0 then
			for i = 1, #all_live do
				local e = all_live[i]
				for j = 1, #leaders do
					local L = leaders[j]
					if L.u ~= e.u then
						local dx = e.x - L.x
						local dy = e.y - L.y
						if (dx * dx + dy * dy) <= r2 then
							covered[e.u] = true
							break
						end
					end
				end
			end
		end

		C._k17_aura_leaders = leaders
		C._k17_aura_covered = covered
	end

	bus.add("damage", "k17_aura_guard", function(state, victim, data, comp)
		if (comp ~= "health" and comp ~= "shield") or not victim then
			return 1.0
		end
		if tostring(C.p("k17_aura", "off")) ~= "guard" then
			return 1.0
		end
		if not C._k17_aura_covered[victim] or not C.is_enemy(victim) then
			return 1.0
		end
		local pwr = math.floor(C.num("k17_aura_power", 50, 20, 75) + 0.5)
		return C.clamp(1.0 - pwr / 100.0, 0.25, 1.0)
	end, function()
		return tostring(C.p("k17_aura", "off")) == "guard" and next(C._k17_aura_covered) ~= nil
	end)

	C.add_enemy_speed_contrib("k17_aura_speed", function(state, unit)
		if tostring(C.p("k17_aura", "off")) ~= "speed" or not C._k17_aura_covered[unit] then
			return 1.0
		end
		local pwr = math.floor(C.num("k17_aura_power", 50, 20, 75) + 0.5)
		return 1.0 + pwr / 100.0
	end, function()
		return tostring(C.p("k17_aura", "off")) == "speed" and next(C._k17_aura_covered) ~= nil
	end)

	-- ============================================================ E112：野生冠军怪（非重甲、非 Boss，单位指纹 salt=1201 全端一致）
	C.is_champion_enemy = function(u)
		if not u or not C.is_enemy(u) then return false end
		local pct = math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5)
		if pct <= 0 then
			return false
		end
		if C.is_heavy_enemy(u) or C.is_boss_enemy(u) then
			return false
		end
		local go_id = C.enemy_go_id(u)
		local now = C.now_sec()
		local rec = C._k17_champ_marked[u]
		if type(rec) == "table" and rec.pct == pct and (rec.go_id == nil or go_id == nil or rec.go_id == go_id) then
			rec.seen_t = now
			return rec.yes == true
		end
		local r = C.enemy_roll(u, 1201)
		if r == nil then
			return false
		end
		local yes = (r < (pct / 100.0))
		C._k17_champ_marked[u] = { yes = yes, pct = pct, go_id = go_id, seen_t = now }
		return yes
	end

	C._k17_unit_was_champion = function(u, info)
		local pct = math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5)
		if pct <= 0 or not u then return false end
		local rec = C._k17_champ_marked[u]
		if type(rec) == "table" and rec.pct == pct then
			return rec.yes == true
		end
		if type(info) == "table" and (info.heavy == true or info.boss == true) then
			return false
		end
		return C.is_champion_enemy(u)
	end

	bus.add("hp", "k17_champ_hp", function(state, unit)
		if not C.is_champion_enemy(unit) then
			return 1.0
		end
		return math.floor(C.num("k17_champ_hp", 5, 2, 8) + 0.5)
	end, function()
		return math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) > 0
	end)

	-- ============================================================ E113：精英随机词缀（重甲 / 精英，单位指纹 salt=1301+i 不放回抽 n 个）
	C._k17_affix_pool = function()
		local n = math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5)
		if n <= 0 then
			return 0, nil, ""
		end
		local pool = {}
		local sig_parts = { tostring(n) }
		if C.on("k17_affix_regen_on", true) then
			pool[#pool + 1] = "regen"
			sig_parts[#sig_parts + 1] = "r"
		end
		if C.on("k17_affix_speed_on", true) then
			pool[#pool + 1] = "speed"
			sig_parts[#sig_parts + 1] = "s"
		end
		if C.on("k17_affix_boom_on", true) then
			pool[#pool + 1] = "boom"
			sig_parts[#sig_parts + 1] = "b"
		end
		if C.on("k17_affix_thorns_on", true) then
			pool[#pool + 1] = "thorns"
			sig_parts[#sig_parts + 1] = "t"
		end
		if #pool == 0 then
			return 0, nil, ""
		end
		return n, pool, table.concat(sig_parts, ":")
	end

	C.enemy_affixes = function(u)
		if not u or not C.is_enemy(u) or not C.is_heavy_enemy(u) then
			return nil
		end
		local n, pool, sig = C._k17_affix_pool()
		if n <= 0 or not pool then
			return nil
		end
		local go_id = C.enemy_go_id(u)
		local now = C.now_sec()
		local rec = C._k17_affix_marked[u]
		if type(rec) == "table" and rec.sig == sig and (rec.go_id == nil or go_id == nil or rec.go_id == go_id) then
			rec.seen_t = now
			return rec.set
		end
		local k = math.min(n, #pool)
		local chosen = {}
		local count = 0
		for i = 1, k do
			local r = C.enemy_roll(u, 1301 + i)
			if r == nil then
				return nil
			end
			local idx = math.floor(r * #pool) + 1
			if idx < 1 then idx = 1 end
			if idx > #pool then idx = #pool end
			local name = table.remove(pool, idx)
			if name then
				chosen[name] = true
				count = count + 1
			end
		end
		if count <= 0 then
			return nil
		end
		C._k17_affix_marked[u] = { set = chosen, sig = sig, go_id = go_id, seen_t = now }
		return chosen
	end

	C.enemy_has_affix = function(u, name)
		if not u or not name then return false end
		local set = C.enemy_affixes(u)
		return type(set) == "table" and set[name] == true
	end

	C._k17_unit_had_affix = function(u, name)
		if not u or not name then return false end
		local n, _, sig = C._k17_affix_pool()
		if n <= 0 then return false end
		local rec = C._k17_affix_marked[u]
		if type(rec) == "table" and rec.sig == sig and type(rec.set) == "table" then
			return rec.set[name] == true
		end
		return C.enemy_has_affix(u, name)
	end

	-- E113 加速词缀：移速 × 1.3（仅本机主端敌人）
	C.add_enemy_speed_contrib("k17_affix_speed", function(state, unit)
		if C.enemy_has_affix(unit, "speed") then
			return 1.3
		end
		return 1.0
	end, function()
		return math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0 and C.on("k17_affix_speed_on", true)
	end)

	-- E113 反伤词缀：在开枪潜兵本机结算，单次封顶 25 点、每名潜兵 0.3 秒冷却，排除 command_slave 防重复算
	-- 原版依据：lua__components__health_component.lua:476-530 (command_master do_damage) / L703-730 (filter_slave_command) / L761-766 (command_slave)
	C._observe_k17_thorns = function(unit, dmg, comp_name)
		if (C._elite_in_cs or 0) > 0 then return end
		if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) <= 0 or not C.on("k17_affix_thorns_on", true) then
			return
		end
		if type(dmg) ~= "number" or dmg <= 0 or not unit then return end
		local stack = bus._dmg_stack
		local top = type(stack) == "table" and stack[#stack] or nil
		if not top or top.comp ~= comp_name or top.victim ~= unit or type(top.data) ~= "table" then
			return
		end
		local data = top.data
		if data._hb_internal or data._hb_thorns or data._hb_shared then
			return
		end
		if not C.is_enemy(unit) or not C.enemy_has_affix(unit, "thorns") then
			return
		end
		local shooter = data.owner_unit
		if not (shooter and C.is_player(shooter)) then
			shooter = data.attacker_unit
		end
		if not shooter or shooter == unit or not C.unit_alive(shooter) or not C.is_player(shooter) then
			return
		end
		local state = top.state or C.current_game_state()
		if not C._k17_is_local_master_player(state, shooter) then
			return
		end
		if C.is_unit_dead(state, shooter) or C.is_unit_downed(state, shooter) or C.is_unit_seated(state, shooter) then
			return
		end
		local now = C.now_sec()
		if (now - (C._k17_thorns_cd[shooter] or -100)) < 0.3 then
			return
		end
		local pct = math.floor(C.num("k17_affix_thorns_pct", 20, 10, 50) + 0.5)
		local reflect = math.min(25.0, dmg * (pct / 100.0))
		if not C.is_finite(reflect) or reflect <= 0 then
			return
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then
			return
		end
		C._k17_thorns_cd[shooter] = now
		pcall(ea.queue_command_master, shooter, "health", "do_damage", {
			power = reflect,
			armorignore = true,
			ignore_armor = true,
			ignore_shields = true,
			ignore_authoritative = true,
			angle_incidence = 0,
			angle_hit = 0,
			owner_unit = nil,
			attacker_unit = unit,
			_hb_internal = true,
			_hb_thorns = true,
		})
	end

	local function finish_elite_cs(ok, ...)
		C._elite_in_cs = math.max(0, (C._elite_in_cs or 1) - 1)
		if not ok then
			error((...), 0)
		end
		return ...
	end

	C._wrap_elite_hc_cs = function(hc)
		if type(hc) ~= "table" or type(hc.command_slave) ~= "function" or rawget(hc, "_hb_ctl_elite_hc_cs") then
			return false
		end
		local orig_cs = hc.command_slave
		hc.command_slave = function(self, unit, ctx, cmd, data, ...)
			if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) <= 0 then
				return orig_cs(self, unit, ctx, cmd, data, ...)
			end
			C._elite_in_cs = (C._elite_in_cs or 0) + 1
			return finish_elite_cs(pcall(orig_cs, self, unit, ctx, cmd, data, ...))
		end
		hc._hb_ctl_elite_hc_cs = true
		C.log("装上了：HealthComponent.command_slave (k17_thorns_guard)", "INFO")
		return true
	end

	if type(bus.add_dmg_observer_gate) == "function" then
		bus.add_dmg_observer_gate("k17_thorns", function()
			return math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0
		end)
	end

	C._wrap_elite_thorns_calc = function(cls, mark, comp_name, label)
		if type(cls) ~= "table" or type(cls.calculate_damage) ~= "function" or rawget(cls, mark) then
			return false
		end
		local orig_calc = cls.calculate_damage
		cls.calculate_damage = function(unit, ...)
			if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) <= 0 then
				return orig_calc(unit, ...)
			end
			local dmg, r2, r3, r4 = orig_calc(unit, ...)
			if type(dmg) == "number" and dmg > 0 then
				local ok_t, err_t = pcall(C._observe_k17_thorns, unit, dmg, comp_name)
				if not ok_t then
					C.log_limited("k17_thorns:" .. comp_name, err_t)
				end
			end
			return dmg, r2, r3, r4
		end
		cls[mark] = true
		C.log("装上了：" .. label, "INFO")
		return true
	end

	-- ============================================================ E114 + E108 + E112 敌军额外体型接口（供 custom_modifiers.lua 调用）
	-- 合并「成长 × 冠军 × 乱序」，先钳到 0.5~1.8，再由 custom_modifiers.safe_scale 最终钳 0.4~3.0；
	-- 冠军与 Boss 不吃体型乱序。
	C.enemy_scale_active = function()
		if math.floor(C.num("k17_grow_scale", 0, 0, 10) + 0.5) > 0 then
			return true
		end
		if math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) > 0 then
			return true
		end
		local smin = C.num("k17_size_min", 1.0, 0.5, 1.0)
		local smax = C.num("k17_size_max", 1.0, 1.0, 1.8)
		if math.abs(smin - 1.0) > 1e-4 or math.abs(smax - 1.0) > 1e-4 then
			return true
		end
		return false
	end

	C.enemy_scale_extra = function(state, u)
		if not u or not C.is_enemy(u) then
			return 1.0
		end
		local mult = 1.0

		-- E108 阵亡成长体型
		local grow_sc = math.floor(C.num("k17_grow_scale", 0, 0, 10) + 0.5)
		if grow_sc > 0 then
			local lvl = C._k17_lock_unit_grow_level(state, u)
			if lvl > 0 then
				mult = mult * (1.0 + lvl * (grow_sc / 100.0))
			end
		end

		-- E112 野生冠军怪体型
		local is_champ = C.is_champion_enemy(u)
		if is_champ then
			mult = mult * C.num("k17_champ_scale", 1.4, 1.2, 1.6)
		end

		-- E114 敌军体型随机乱序（冠军与 Boss 不吃乱序）
		if not is_champ and not C.is_boss_enemy(u) then
			local smin = C.num("k17_size_min", 1.0, 0.5, 1.0)
			local smax = C.num("k17_size_max", 1.0, 1.0, 1.8)
			if math.abs(smin - 1.0) > 1e-4 or math.abs(smax - 1.0) > 1e-4 then
				if smin > smax then
					smin, smax = smax, smin
				end
				local r = C.enemy_roll(u, 1401)
				if r ~= nil then
					mult = mult * (smin + r * (smax - smin))
				end
			end
		end

		return C.clamp(mult, 0.5, 1.8)
	end

	-- ============================================================ 5.1 老毛病补做 + E110 + E112 + E113 统一死亡事件
	C._k17_death_gate = function()
		local rev = tostring(C.p("k17_revenge", "off"))
		if rev == "any" or rev == "heavy" then
			return true
		end
		local st = C.current_game_state()
		if type(st) ~= "table" or st.is_server ~= true then
			return false
		end
		if tostring(C.p("corpse_boom", "off")) ~= "off" then return true end
		if math.floor(C.num("death_split", 0, 0, 6) + 0.5) > 0 then return true end
		if math.floor(C.num("kill_loot_pct", 0, 0, 100) + 0.5) > 0 then return true end
		if C._k17_has_enemy_corpse_binding() then return true end
		if math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) > 0 and C.on("k17_champ_loot_on", true) then
			return true
		end
		if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0 and C.on("k17_affix_boom_on", true) then
			return true
		end
		return false
	end

	C._on_k17_enemy_dead = function(state, unit, pos, info)
		if type(state) ~= "table" or not unit then return end
		local now = C.now_sec()
		local is_heavy = (type(info) == "table" and info.heavy == true) or C.is_heavy_enemy(unit)
		local is_owned = (type(info) == "table" and info.owned == true)

		-- 1) E110 同伴阵亡狂暴（全员每台机器各自更新同名单，包含所有存活敌军）
		local rev = tostring(C.p("k17_revenge", "off"))
		if (rev == "any" or (rev == "heavy" and is_heavy)) and type(pos) == "table" then
			local rad = math.floor(C.num("k17_revenge_radius", 12, 6, 20) + 0.5)
			local dur = math.floor(C.num("k17_revenge_dur", 8, 4, 15) + 0.5)
			local r2 = rad * rad
			local slaves = C._k17_all_slave_enemies(state)
			if type(slaves) == "table" then
				local target_until = now + dur
				for eu in pairs(slaves) do
					if eu and eu ~= unit and C.unit_alive(eu) and not C.is_unit_dead(state, eu) then
						local ep = C._read_unit_pos_tbl(eu)
						if ep then
							local dx = ep.x - (pos.x or 0)
							local dy = ep.y - (pos.y or 0)
							if (dx * dx + dy * dy) <= r2 then
								local prev = C._k17_revenge_until[eu]
								local prev_t = (type(prev) == "table" and prev.until_t) or 0
								C._k17_revenge_until[eu] = {
									until_t = math.max(prev_t, target_until),
									go_id = C.enemy_go_id(eu),
								}
							end
						end
					end
				end
			end
		end

		-- 以下刷怪 / 爆炸 / 掉落仅房主权威执行
		if state.is_server ~= true or type(pos) ~= "table" then
			return
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" then
			return
		end
		local vec_pos = C._enemy_make_vec3(pos.x or 0, pos.y or 0, pos.z or 0)

		-- 2) 5.1 客机负责怪补做（404 尸爆 / 合体自爆 / 405 分裂 / 杀重甲掉落）+ E113 尸爆词缀合并去重
		local cb = tostring(C.p("corpse_boom", "off"))
		local bind_dmg = 0
		if type(cm.resolve_profile) == "function" then
			local ok_p, eprof = pcall(cm.resolve_profile, state, unit)
			if ok_p and type(eprof) == "table" and tonumber(eprof.corpse_boom_dmg) then
				bind_dmg = tonumber(eprof.corpse_boom_dmg) or 0
			end
		end
		local has_affix_boom = C._k17_unit_had_affix(unit, "boom")
		local already_cmod = (type(cm.counted_kills) == "table" and cm.counted_kills[unit] == true)
		local cmod_would_boom = (cb == "poison") or (cb == "small") or (cb == "heavy" and is_heavy) or (bind_dmg > 0)

		if not is_owned and not already_cmod then
			if type(cm.counted_kills) == "table" then
				cm.counted_kills[unit] = true
			end
			-- 尸爆（404 + 合体自爆 + E113 尸爆词缀合并，只炸一次取最大；exp_chain 客机怪拿不到是否爆炸击杀故跳过）
			if type(cm.safe_explosion) == "function" then
				if cb == "poison" then
					local dmg = is_heavy and 260 or 140
					local rad = is_heavy and 6.0 or 4.0
					if bind_dmg > 0 or has_affix_boom then
						dmg = math.max(dmg, bind_dmg, (is_heavy or has_affix_boom) and 480 or 220)
						rad = math.max(rad, (is_heavy or has_affix_boom) and 6.0 or 4.2)
					end
					pcall(cm.safe_explosion, state, vec_pos, dmg, rad, nil, { "poison_damage", "poison_slow" })
				elseif cb == "small" or (cb == "heavy" and is_heavy) or bind_dmg > 0 or has_affix_boom then
					local base_dmg = (is_heavy or has_affix_boom) and 480 or 220
					local dmg = math.max(bind_dmg, base_dmg)
					local rad = (is_heavy or has_affix_boom) and 6.0 or 3.8
					pcall(cm.safe_explosion, state, vec_pos, dmg, rad, nil)
				end
			end

			-- 405 死亡分裂（只重甲、只 1 层，共用 cm.split_children 防递归）
			local dsplit = math.floor(C.num("death_split", 0, 0, 6) + 0.5)
			if dsplit > 0 and is_heavy and type(cm.safe_spawn_ring) == "function" then
				cm.split_children = cm.split_children or {}
				if not cm.split_children[unit] then
					cm.split_children[unit] = true
					pcall(cm.safe_spawn_ring, state, vec_pos, math.min(6, dsplit), "rush", 2, 5, true)
				end
			end

			-- 杀重甲掉落（kill_loot_pct，共用 cm.last_loot_at 12 秒冷却）
			local loot_pct = math.floor(C.num("kill_loot_pct", 0, 0, 100) + 0.5)
			if is_heavy and loot_pct > 0 and type(cm.safe_drop_strat) == "function" and (now - (cm.last_loot_at or 0)) >= 12 then
				if (C._k17_rand() * 100.0) < loot_pct then
					local strat = C._k17_pick_loot_strat()
					local ok_d, dropped = pcall(cm.safe_drop_strat, state, strat, vec_pos)
					if ok_d and dropped then
						cm.last_loot_at = now
					end
				end
			end
		elseif is_owned and has_affix_boom and not cmod_would_boom then
			-- 房主主端怪：404 / 405 / kill_loot_pct 已走 custom_modifiers 原路不重复；
			-- 仅当 404 与合体均不会炸时，补做 E113 尸爆词缀（heavy 档 480 / 6.0）
			if type(cm.safe_explosion) == "function" then
				pcall(cm.safe_explosion, state, vec_pos, 480, 6.0, nil)
			end
		end

		-- 3) E112 野生冠军怪击杀掉补给（独立于 kill_loot_pct 的 12s 冷却，但自带 8s 冷却 + 14m/20s 同点去重，防与 IFV 卸兵叠加堆叠蓝色战备）
		if C.on("k17_champ_loot_on", true) and C._k17_unit_was_champion(unit, info)
			and type(cm.safe_drop_strat) == "function" then
			local cd = C.K17_CHAMP_LOOT_CD or 8.0
			local can_drop = (C._k17_champ_loot_last_t == nil) or ((now - C._k17_champ_loot_last_t) >= cd)
			local px, py = nil, nil
			if can_drop and vec_pos ~= nil then
				local V3 = rawget(_G, "Vector3")
				if type(V3) == "table" and type(V3.to_elements) == "function" then
					local ok_e, ex, ey = pcall(V3.to_elements, vec_pos)
					if ok_e and type(ex) == "number" and type(ey) == "number" then px, py = ex, ey end
				elseif type(vec_pos) == "table" then
					px = tonumber(vec_pos.x) or tonumber(vec_pos[1])
					py = tonumber(vec_pos.y) or tonumber(vec_pos[2])
				end
				if px ~= nil and py ~= nil then
					local spots = C._k17_champ_loot_spots or {}
					local ttl = C.K17_CHAMP_LOOT_SPOT_TTL or 20.0
					local r2 = (C.K17_CHAMP_LOOT_SPOT_RADIUS or 14.0) ^ 2
					local kept = {}
					for i = 1, #spots do
						local sp = spots[i]
						if type(sp) == "table" and (now - (sp.t or 0)) < ttl then
							kept[#kept + 1] = sp
							local dx, dy = px - sp.x, py - sp.y
							if (dx * dx + dy * dy) <= r2 then
								can_drop = false
							end
						end
					end
					C._k17_champ_loot_spots = kept
				end
			end
			if can_drop then
				local strat = C._k17_pick_loot_strat()
				local ok_d, dropped = pcall(cm.safe_drop_strat, state, strat, vec_pos)
				if ok_d and dropped ~= false then
					C._k17_champ_loot_last_t = now
					if px ~= nil and py ~= nil then
						local spots = C._k17_champ_loot_spots or {}
						spots[#spots + 1] = { x = px, y = py, t = now }
						C._k17_champ_loot_spots = spots
					end
				end
			end
		end
	end

	C.add_enemy_scan_gate("k17_death", C._k17_death_gate)
	C.on_enemy_dead("k17_death", C._on_k17_enemy_dead, C._k17_death_gate)

	-- ============================================================ E108 + E112 + E113 + E115 新刷怪事件
	-- C-0 preexisting 旧怪不会触发此回调：E115 不会给旧精英补刷跟班；E108 在后续首次查询时按当前等级锁定。
	C._k17_spawn_gate = function()
		if C._k17_grow_enabled() then return true end
		if math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) > 0 then return true end
		if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0 then return true end
		local st = C.current_game_state()
		if type(st) == "table" and st.is_server == true and math.floor(C.num("k17_escort", 0, 0, 4) + 0.5) > 0 then
			return true
		end
		return false
	end

	C._on_k17_enemy_spawned = function(state, unit, info)
		if type(state) ~= "table" or not unit then return end
		local need_hp_sync = false

		-- E108：新刷出来的怪锁定出生这一刻的阵亡成长等级
		if C._k17_grow_enabled() then
			local lvl = C._k17_lock_unit_grow_level(state, unit)
			if lvl > 0 and math.floor(C.num("k17_grow_hp", 0, 0, 30) + 0.5) > 0 then
				need_hp_sync = true
			end
		end

		-- E112：预缓存冠军标记，保证即刻暴毙也能在死亡回调识别，且出生即应用冠军血量
		if math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) > 0 then
			if C.is_champion_enemy(unit) then
				need_hp_sync = true
			end
		end

		-- E113：预缓存精英词缀（保证即刻暴毙也能识别尸爆词缀）
		if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0 and type(info) == "table" and info.heavy then
			C.enemy_affixes(unit)
		end

		if need_hp_sync and type(bus.apply_unit_hp) == "function" and type(bus.hp_mult) == "function" then
			local want = bus.hp_mult(state, unit)
			if math.abs(want - 1.0) > 1e-4 then
				pcall(bus.apply_unit_hp, state, unit, want)
			end
		end

		-- E115：精英出生自带跟班（仅房主，GARRISON_POOL.rush 轻型杂兵，排除 split_children 绝不递归）
		local escort_n = math.floor(C.num("k17_escort", 0, 0, 4) + 0.5)
		if escort_n > 0 and state.is_server == true and type(info) == "table" and info.heavy == true then
			local cm = rawget(_G, "CustomModifiersMod")
			if type(cm) == "table" and type(cm.safe_spawn_ring) == "function" then
				local split_tbl = type(cm.split_children) == "table" and cm.split_children or nil
				if not (split_tbl and split_tbl[unit]) then
					local go_id = C.enemy_go_id(unit)
					local prev = C._k17_escort_done[unit]
					local already = type(prev) == "table" and (prev.go_id == nil or go_id == nil or prev.go_id == go_id)
					if not already then
						local p = C._read_unit_pos_tbl(unit)
						if p then
							C._k17_escort_done[unit] = { t = C.now_sec(), go_id = go_id }
							local vec_pos = C._enemy_make_vec3(p.x, p.y, p.z)
							pcall(cm.safe_spawn_ring, state, vec_pos, escort_n, "rush", 2, 5, true)
						end
					end
				end
			end
		end
	end

	C.add_enemy_scan_gate("k17_spawn", C._k17_spawn_gate)
	C.on_enemy_spawned("k17_spawn", C._on_k17_enemy_spawned, C._k17_spawn_gate)

	-- ============================================================ E111 / E113 持续回血 + E116 Boss 血量阈值召唤（0.25s 步进）
	C.step_k17_regen = function(state, step_dt)
		if step_dt <= 0 then return end
		local aura_regen = (tostring(C.p("k17_aura", "off")) == "regen") and next(C._k17_aura_covered) ~= nil
		local affix_regen = (math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0) and C.on("k17_affix_regen_on", true)
		if not aura_regen and not affix_regen then
			return
		end
		local masters = C._enemy_owned_units(state)
		if type(masters) ~= "table" then return end
		local em = type(state) == "table" and state.entity_manager or nil
		local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
		local aura_pct = aura_regen and (math.floor(C.num("k17_aura_power", 50, 20, 75) + 0.5) / 10.0) or 0

		for u in pairs(masters) do
			if u and C.unit_alive(u) and C.enemy_is_owned(state, u) then
				local total_pct = 0
				if aura_regen and C._k17_aura_covered[u] then
					total_pct = total_pct + aura_pct
				end
				if affix_regen and C.enemy_has_affix(u, "regen") then
					total_pct = total_pct + 2.0
				end
				if total_pct > 0 then
					C._heal_enemy_master_pct(state, hcomp, u, total_pct, step_dt)
				end
			end
		end
	end

	-- E116：Boss 血量阈值召唤小怪（仅房主，扫描全图活 Boss 含客机主端，每阈值只触发一次，每次 tick 最多触发一个阈值错峰守上限）
	C.step_k17_boss_call = function(state, now)
		local mode = tostring(C.p("k17_boss_call", "off"))
		if mode ~= "half" and mode ~= "three" then
			if next(C._k17_boss_called) ~= nil then
				C._k17_boss_called = {}
			end
			return
		end
		if type(state) ~= "table" or state.is_server ~= true then
			return
		end
		local cm = rawget(_G, "CustomModifiersMod")
		if type(cm) ~= "table" or type(cm.safe_spawn_ring) ~= "function" then
			return
		end
		local slaves = C._k17_all_slave_enemies(state)
		if type(slaves) ~= "table" then return end

		local call_n = math.floor(C.num("k17_boss_call_n", 6, 4, 12) + 0.5)
		local thresholds = (mode == "three") and C.K17_BOSS_TH_THREE or C.K17_BOSS_TH_HALF

		for u in pairs(slaves) do
			if u and C.unit_alive(u) and C.is_boss_enemy(u) then
				local m_hs = C.health_master_state(state, u)
				local s_hs = C.health_slave_state(state, u)
				local hs = m_hs or s_hs
				if type(hs) == "table" then
					local cons = tonumber(hs.constitution) or 0
					local cur = (type(m_hs) == "table" and tonumber(m_hs.hitpoints_real))
						or tonumber(hs.hitpoints) or tonumber(hs.hitpoints_real)
					local max_hp = tonumber(hs.max_hitpoints)
					local dead = (type(s_hs) == "table" and s_hs.is_dead == true)
						or (type(m_hs) == "table" and m_hs.is_dead == true)
						or (cur == nil) or (cur <= 0) or (cur <= cons)
					if not dead and type(max_hp) == "number" and max_hp > 0 then
						local ratio = cur / max_hp
						local go_id = C.enemy_go_id(u)
						local rec = C._k17_boss_called[u]
						if type(rec) ~= "table" or (rec.go_id ~= nil and go_id ~= nil and rec.go_id ~= go_id) then
							rec = { fired = {}, go_id = go_id, seen_t = now }
							C._k17_boss_called[u] = rec
						else
							rec.seen_t = now
							if go_id ~= nil then rec.go_id = go_id end
						end
						for i = 1, #thresholds do
							local th = thresholds[i]
							if ratio <= th + 1e-6 and not rec.fired[th] then
								rec.fired[th] = true
								local p = C._read_unit_pos_tbl(u)
								if p then
									local vec_pos = C._enemy_make_vec3(p.x, p.y, p.z)
									pcall(cm.safe_spawn_ring, state, vec_pos, call_n, "rush", 4, 10, true)
								end
								break
							end
						end
					end
				end
			end
		end
	end

	-- ============================================================ E111 头目光圈 + E112 冠军小圈 + E113 词缀精英小圈（每 0.5s 本机画）
	C._k17_draw_nearest_rings = function(list, ref_pos, radius, max_n, out_drawn)
		local n = #list
		if n == 0 then return 0 end
		if n > max_n and type(ref_pos) == "table" then
			local rx, ry = ref_pos.x or 0, ref_pos.y or 0
			for i = 1, n do
				local item = list[i]
				local dx = (item.x or 0) - rx
				local dy = (item.y or 0) - ry
				item.d2 = dx * dx + dy * dy
			end
			table.sort(list, function(a, b) return (a.d2 or 0) < (b.d2 or 0) end)
		end
		local limit = math.min(n, max_n)
		local drawn = 0
		for i = 1, limit do
			local u = list[i].u
			if C.enemy_ring(u, radius) then
				drawn = drawn + 1
				if type(out_drawn) == "table" then
					out_drawn[u] = true
				end
			end
		end
		return drawn
	end

	C.step_k17_rings = function(state, dt)
		local aura = tostring(C.p("k17_aura", "off"))
		local want_aura_ring = (aura == "guard" or aura == "speed" or aura == "regen") and C.on("k17_aura_ring_on", true)
		local want_champ_ring = math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) > 0
		local want_affix_ring = math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) > 0
		if not want_aura_ring and not want_champ_ring and not want_affix_ring then
			C._k17_ring_acc = 0.5
			return
		end
		C._k17_ring_acc = (C._k17_ring_acc or 0.5) + dt
		if C._k17_ring_acc < 0.5 then
			return
		end
		C._k17_ring_acc = C._k17_ring_acc - 0.5
		if C._k17_ring_acc >= 0.5 then C._k17_ring_acc = 0 end

		local ref_pos = C._k17_local_player_pos(state)
		local aura_drawn = {}

		-- 1) E111 头目光环（优先画，离本机潜兵最近的最多 8 个）
		if want_aura_ring and #C._k17_aura_leaders > 0 then
			local rad = math.floor(C.num("k17_aura_radius", 10, 6, 16) + 0.5)
			local copy = {}
			for i = 1, #C._k17_aura_leaders do
				local L = C._k17_aura_leaders[i]
				if C.unit_alive(L.u) then
					copy[#copy + 1] = { u = L.u, x = L.x, y = L.y }
				end
			end
			C._k17_draw_nearest_rings(copy, ref_pos, rad, C.K17_AURA_MAX_RINGS, aura_drawn)
		end

		-- 2) E112 野生冠军怪 + E113 有词缀的精英：脚下画最小一档蓝色小圈（6m / 075x），跳过刚画过 E111 大圈的头目不占配额
		if want_champ_ring or want_affix_ring then
			local slaves = C._k17_all_slave_enemies(state)
			if type(slaves) == "table" then
				local smalls = {}
				for eu in pairs(slaves) do
					if eu and not aura_drawn[eu] and C.unit_alive(eu) and not C.is_unit_dead(state, eu) then
						local show = (want_champ_ring and C.is_champion_enemy(eu))
							or (want_affix_ring and C.enemy_affixes(eu) ~= nil)
						if show then
							local p = C._read_unit_pos_tbl(eu)
							if p then
								smalls[#smalls + 1] = { u = eu, x = p.x, y = p.y }
							end
						end
					end
				end
				C._k17_draw_nearest_rings(smalls, ref_pos, C.K17_SMALL_RING_RADIUS, C.K17_SMALL_RING_MAX)
			end
		end
	end

	-- ============================================================ K18 三族招牌兵种魔改（E117～E123）
	-- 1) K18 敌军表层贡献（与 K16 共享冷却字段经 enemy_params.combine_ctl_ops 合并连乘、只钳一次 >= 0.25s；
	--    与 better_gear 7 个敌军字段零重叠；追踪球 units 层绝不触碰 explosive_info）
	C.add_enemy_layer_contrib("k18", function(layer)
		local parts = {}

		-- E117：冲锋怪强化（bug_tank / bug_tank_heavy / cyborg_dog）
		local charge_cd = C.num("k18_charge_cd", 1.0, 0.25, 1.0)
		if math.abs(charge_cd - 1.0) > 1e-4 then
			for i = 1, #C.K18_CHARGER_ENEMIES do
				local ne = C.ensure_enemy_name_entry(layer, C.K18_CHARGER_ENEMIES[i])
				C.merge_enemy_op(ne, "enemy_info.rush_cooldown", { mult = charge_cd, min = 0.25, only_if_pos = true })
			end
			parts[#parts + 1] = string.format("ccd:%.2f", charge_cd)
		end

		local charge_dur = C.num("k18_charge_dur", 1.0, 1.0, 2.5)
		if math.abs(charge_dur - 1.0) > 1e-4 then
			for i = 1, #C.K18_CHARGER_ENEMIES do
				local ne = C.ensure_enemy_name_entry(layer, C.K18_CHARGER_ENEMIES[i])
				C.merge_enemy_op(ne, "enemy_info.rush_time", { mult = charge_dur, min = 0.5, only_if_pos = true })
			end
			parts[#parts + 1] = string.format("cdur:%.2f", charge_dur)
		end

		if C.on("k18_charge_nostun_on", false) then
			-- 坦克虫 / 巨兽撞障停顿压至 0.1s（bug_tank_states.lua:335, 473-488）；
			-- 猎犬绝不把 rush_hit_obstacle_stun_effect 置 nil（会崩且永久卡冲锋态），由下方 CyborgDogStateRush.update 挂钩处理
			for i = 1, #C.K18_TANK_ENEMIES do
				local ne = C.ensure_enemy_name_entry(layer, C.K18_TANK_ENEMIES[i])
				C.merge_enemy_op(ne, "enemy_info.rush_hit_obstacle_time", { set = 0.1 })
			end
			parts[#parts + 1] = "cnst:1"
		end

		-- E118：穿刺虫（bug_impaler，unknown_6ea25fd7779e42ce.lua:60, 76）
		local imp_n = math.floor(C.num("k18_impaler_n", 3, 3, 8) + 0.5)
		if imp_n ~= 3 then
			local ne = C.ensure_enemy_name_entry(layer, "bug_impaler")
			C.merge_enemy_op(ne, "enemy_info.burrow_num_tentacles", { set = imp_n, round = true, min = 3, max = 8 })
			parts[#parts + 1] = "impn:" .. tostring(imp_n)
		end

		local imp_cd = C.num("k18_impaler_cd", 1.0, 0.3, 1.0)
		if math.abs(imp_cd - 1.0) > 1e-4 then
			local ne = C.ensure_enemy_name_entry(layer, "bug_impaler")
			C.merge_enemy_op(ne, "enemy_info.burrow_cooldown", { mult = imp_cd, min = 0.25, only_if_pos = true })
			parts[#parts + 1] = string.format("impcd:%.2f", imp_cd)
		end

		-- E119：光能方尖碑（illuminate_obelisk，unknown_29b35790429feb3f.lua:42, 53；rpc_shield_wall_create 长度 uint16，封顶 80 安全）
		local ob_len = C.num("k18_obelisk_len", 1.0, 1.0, 2.0)
		if math.abs(ob_len - 1.0) > 1e-4 then
			local ne = C.ensure_enemy_name_entry(layer, "illuminate_obelisk")
			C.merge_enemy_op(ne, "enemy_info.shield_wall_max_length", { mult = ob_len, round = true, min = 6, max = 80, only_if_pos = true })
			parts[#parts + 1] = string.format("oblen:%.2f", ob_len)
		end

		local ob_cd = C.num("k18_obelisk_cd", 1.0, 0.3, 1.0)
		if math.abs(ob_cd - 1.0) > 1e-4 then
			local ne = C.ensure_enemy_name_entry(layer, "illuminate_obelisk")
			C.merge_enemy_op(ne, "enemy_info.shield_wall_cooldown", { mult = ob_cd, min = 0.25, only_if_pos = true })
			parts[#parts + 1] = string.format("obcd:%.2f", ob_cd)
		end

		-- E120：生化人 IFV（cyborg_ifv，unknown_4416df1fae81a390.lua:7, 22）
		local ifv_cd = math.floor(C.num("k18_ifv_cd", 15, 4, 15) + 0.5)
		if ifv_cd ~= 15 then
			local ne = C.ensure_enemy_name_entry(layer, "cyborg_ifv")
			C.merge_enemy_op(ne, "enemy_info.spawn_group_cooldown", { set = ifv_cd, min = 0.25 })
			parts[#parts + 1] = "ifvcd:" .. tostring(ifv_cd)
		end

		local ifv_mult = math.floor(C.num("k18_ifv_mult", 1, 1, 3) + 0.5)
		if ifv_mult ~= 1 then
			local ne = C.ensure_enemy_name_entry(layer, "cyborg_ifv")
			C.merge_enemy_op(ne, "enemy_info.spawn_amount", { mult = ifv_mult, round = true, min = 1, only_if_pos = true })
			parts[#parts + 1] = "ifvm:" .. tostring(ifv_mult)
		end

		-- E122：巨型生化人弃盾前压（cyborg_hulk，cyborg_hulk_states.lua:158, 220, 494；enemy_component.lua:1749 <= angle/360，置 -1 彻底不举盾）
		if C.on("k18_hulk_noshield_on", false) then
			local ne = C.ensure_enemy_name_entry(layer, "cyborg_hulk")
			C.merge_enemy_op(ne, "enemy_info.shield_players_within_angle", { set = -1 })
			parts[#parts + 1] = "hns:1"
		end

		-- E123：光能追踪混乱球（units 表层，每台机器改同一张单位表，主从血量上限天然一致；绝不改 explosive_info）
		local orb_spd = C.num("k18_orb_speed", 1.0, 1.0, 2.5)
		local orb_hp = C.num("k18_orb_hp", 1.0, 1.0, 3.0)
		if math.abs(orb_spd - 1.0) > 1e-4 or math.abs(orb_hp - 1.0) > 1e-4 then
			for i = 1, #C.K18_HOMING_ORB_UNITS do
				local ue = C.ensure_enemy_unit_entry(layer, C.K18_HOMING_ORB_UNITS[i])
				if math.abs(orb_spd - 1.0) > 1e-4 then
					C.merge_enemy_op(ue, "homing_info.max_velocity", { mult = orb_spd, min = 0.5, only_if_pos = true })
					C.merge_enemy_op(ue, "homing_info.acceleration", { mult = orb_spd, min = 0.5, only_if_pos = true })
					C.merge_enemy_op(ue, "homing_info.start_velocity", { mult = orb_spd, min = 0.5, only_if_pos = true })
				end
				if math.abs(orb_hp - 1.0) > 1e-4 then
					C.merge_enemy_op(ue, "health_info.health", { mult = orb_hp, round = true, min = 1, max = 32000, only_if_pos = true })
				end
			end
			if math.abs(orb_spd - 1.0) > 1e-4 then
				parts[#parts + 1] = string.format("ospd:%.2f", orb_spd)
			end
			if math.abs(orb_hp - 1.0) > 1e-4 then
				parts[#parts + 1] = string.format("ohp:%.2f", orb_hp)
			end
		end

		return table.concat(parts, ";")
	end)

	-- K18 公共向量坐标读取辅助（兼容 boxed 表与引擎 Vector3 userdata）
	C._k18_read_xyz = function(v)
		if v == nil then return nil end
		if type(v) == "table" then
			local x, y, z = tonumber(v.x), tonumber(v.y), tonumber(v.z)
			if x and y then
				return { x = x, y = y, z = z or 0 }
			end
		end
		local V3 = rawget(_G, "Vector3")
		if type(V3) == "table" and type(V3.x) == "function" then
			local ok_x, x = pcall(V3.x, v)
			local ok_y, y = pcall(V3.y, v)
			local ok_z, z = pcall(V3.z, v)
			if ok_x and ok_y and type(x) == "number" and type(y) == "number" then
				return { x = x, y = y, z = (ok_z and type(z) == "number") and z or 0 }
			end
		end
		local ok_c, x, y, z = pcall(function() return v.x, v.y, v.z end)
		if ok_c and type(x) == "number" and type(y) == "number" then
			return { x = x, y = y, z = tonumber(z) or 0 }
		end
		return nil
	end

	C._k18_physics_world = function(state)
		local wp = type(state) == "table" and state.world_proxy or nil
		if type(wp) == "table" and type(wp.get_physics_world) == "function" then
			local ok, pw = pcall(wp.get_physics_world, wp)
			if ok and pw ~= nil then return pw end
		end
		local world = (type(wp) == "table" and type(wp.get_world) == "function") and select(2, pcall(wp.get_world, wp))
			or (type(state) == "table" and state.world) or nil
		if not world then
			local wm = rawget(_G, "WorldManager")
			if type(wm) == "table" and type(wm.get_world_proxy) == "function" then
				local ok_p, wp2 = pcall(wm.get_world_proxy, wm, "game_world")
				if ok_p and type(wp2) == "table" and type(wp2.get_world) == "function" then
					local ok_w, w2 = pcall(wp2.get_world, wp2)
					if ok_w and w2 ~= nil then world = w2 end
				end
			end
		end
		local W = rawget(_G, "World")
		if world and type(W) == "table" and type(W.physics_world) == "function" then
			local ok_pw, pw = pcall(W.physics_world, world)
			if ok_pw and pw ~= nil then return pw end
		end
		return nil
	end

	-- 2) E117 猎犬撞墙免晕（cyborg_dog_states.lua:427-429, 462-472, 502-513）
	-- 拦截 L470 对 EntityAux.queue_command_master(..., "status", "add_status", rush_hit_obstacle_stun_effect) 的调用，
	-- 清掉 hit_obstacle 并照 L463-464 原版写法干净切回 CyborgDogStateAttack（绝不把 stun 模板置 nil）
	-- 2026-12-10 性能（jit.off 解释器）：以前开着时每只冲锋中的猎犬每帧都新建拦截闭包 + 覆写表 + { pcall(...) } 结果表，
	-- 再经 with_overrides 多建几张登记表。现在拦截函数常驻（当前猎犬 / 眩晕效果名放在 C._k18_dr 里，可嵌套），
	-- 直接 保存 → 换上 → pcall → 无条件换回（与 with_overrides 的还原语义一致；没有别处读 EntityAux 的覆写登记）。
	-- 原版 CyborgDogStateRush.update(unit, ctx, dt, comp, full_update) 定 5 参（返回值原样透传前两个）。
	C._k18_dr = C._k18_dr or { unit = nil, eff = nil, suppressed = false, orig = nil }
	local DR = C._k18_dr
	local function dr_intercept(u, cname, cmd, payload, ...)
		if u == DR.unit and cname == "status" and cmd == "add_status" and payload == DR.eff then
			DR.suppressed = true
			return
		end
		return DR.orig(u, cname, cmd, payload, ...)
	end

	C._wrap_k18_dog_rush = function(cls)
		if type(cls) ~= "table" or type(cls.update) ~= "function" or rawget(cls, "_hb_ctl_elite_dog_rush") then
			return false
		end
		local orig_upd = cls.update
		cls.update = function(unit, ctx, dt, comp, full_update)
			if not C.on("k18_charge_nostun_on", false) then
				return orig_upd(unit, ctx, dt, comp, full_update)
			end
			local st = type(ctx) == "table" and ctx.state or nil
			local settings = type(ctx) == "table" and ctx.settings or nil
			local ei = type(settings) == "table" and C._enemy_inner(settings.enemy_info) or nil
			local stun_eff = (type(ei) == "table" and type(ei.rush_hit_obstacle_stun_effect) == "string")
				and ei.rush_hit_obstacle_stun_effect or "dog_hit_obstacle_stun"
			local ea = rawget(_G, "EntityAux")
			local orig_qcm = type(ea) == "table" and ea.queue_command_master or nil
			local suppressed = false
			local ok, r1, r2
			if type(ea) == "table" and type(orig_qcm) == "function" then
				local p_unit, p_eff, p_sup, p_orig = DR.unit, DR.eff, DR.suppressed, DR.orig
				DR.unit, DR.eff, DR.suppressed, DR.orig = unit, stun_eff, false, orig_qcm
				ea.queue_command_master = dr_intercept
				ok, r1, r2 = pcall(orig_upd, unit, ctx, dt, comp, full_update)
				ea.queue_command_master = orig_qcm
				suppressed = DR.suppressed
				DR.unit, DR.eff, DR.suppressed, DR.orig = p_unit, p_eff, p_sup, p_orig
			else
				ok, r1, r2 = pcall(orig_upd, unit, ctx, dt, comp, full_update)
			end
			if not ok then
				error(r1, 0)
			end
			if suppressed and type(st) == "table" and st.new_state == nil then
				local hs = st.health_state
				local dead = type(hs) == "table" and hs.is_dead == true
				local sc = rawget(_G, "StatusComponent")
				local stunned = (type(sc) == "table" and type(sc.was_stunned) == "function")
					and (select(2, pcall(sc.was_stunned, unit)) == true) or false
				if not dead and not stunned then
					st.hit_obstacle = nil
					local esm = rawget(_G, "EntityStateMachine")
					local atk_st = rawget(_G, "CyborgDogStateAttack")
					if type(esm) == "table" and type(atk_st) == "table" then
						if type(esm.animation_event) == "function" then
							pcall(esm.animation_event, unit, "charge_abort")
						end
						if type(esm.change_state) == "function" then
							pcall(esm.change_state, unit, ctx, atk_st, nil)
						end
					end
				end
			end
			return r1, r2
		end
		cls._hb_ctl_elite_dog_rush = true
		C.log("装上了：CyborgDogStateRush.update (k18_charge_nostun)", "INFO")
		return true
	end

	-- 3) E120 IFV 断履带继续卸兵（cyborg_ifv_states.lua:201-230, 517, 545-575）
	-- 在 CyborgIfvStateConstitution 内挂独立计时器原地从 j_spawner 刷兵，绝不强切回 SpawnGroup；
	-- 每次进瘫痪最多卸 spawn_amount 只（受 k18_ifv_mult 放大），严格遵守 GameSettings.MAX_NUM_ALLOWED_ENEMIES 上限
	C._k18_count_live_enemies = function(em)
		if type(em) ~= "table" then return 0 end
		local count = 0
		if type(em.all_slaves_iterator) == "function" then
			local ok_i, iter, inv, init = pcall(em.all_slaves_iterator, em, "enemy")
			if ok_i and type(iter) == "function" then
				for _ in iter, inv, init do
					count = count + 1
				end
				return count
			end
		end
		if type(em.get_slave_entities) == "function" then
			local ok_s, slaves = pcall(em.get_slave_entities, em, "enemy")
			if ok_s and type(slaves) == "table" then
				for _ in pairs(slaves) do
					count = count + 1
				end
			end
		end
		return count
	end

	C._wrap_k18_ifv_constitution = function(cls)
		if type(cls) ~= "table" or type(cls.update) ~= "function" or rawget(cls, "_hb_ctl_elite_ifv_cons") then
			return false
		end
		local orig_enter = cls.on_enter
		local orig_upd = cls.update
		local orig_exit = cls.on_exit

		if type(orig_enter) == "function" then
			cls.on_enter = function(unit, ctx, prev_state, params, comp, ...)
				local r = { pcall(orig_enter, unit, ctx, prev_state, params, comp, ...) }
				if type(ctx) == "table" and type(ctx.state) == "table" then
					ctx.state._hb_k18_downed_init = nil
					ctx.state._hb_k18_downed_left = nil
					ctx.state._hb_k18_downed_timer = nil
				end
				if not r[1] then error(r[2], 0) end
				return unpack(r, 2, table.maxn(r))
			end
		end

		if type(orig_exit) == "function" then
			cls.on_exit = function(unit, ctx, next_state, comp, ...)
				if type(ctx) == "table" and type(ctx.state) == "table" then
					ctx.state._hb_k18_downed_init = nil
					ctx.state._hb_k18_downed_left = nil
					ctx.state._hb_k18_downed_timer = nil
				end
				return orig_exit(unit, ctx, next_state, comp, ...)
			end
		end

		cls.update = function(unit, ctx, dt, comp, full_update, ...)
			if not C.on("k18_ifv_downed_on", false) then
				return orig_upd(unit, ctx, dt, comp, full_update, ...)
			end
			local r1, r2, r3 = orig_upd(unit, ctx, dt, comp, full_update, ...)
			local st = type(ctx) == "table" and ctx.state or nil
			if type(st) ~= "table" or st.new_state ~= nil then
				return r1, r2, r3
			end
			local hs = st.health_state
			if (type(hs) == "table" and hs.is_dead == true) or not C.unit_alive(unit) then
				return r1, r2, r3
			end
			local gstate = C.current_game_state()
			if not C.enemy_is_owned(gstate, unit) then
				return r1, r2, r3
			end
			local settings = type(ctx) == "table" and ctx.settings or nil
			local ei = type(settings) == "table" and C._enemy_inner(settings.enemy_info) or nil
			if type(ei) ~= "table" or type(ei.spawn_unit_path) ~= "string" then
				return r1, r2, r3
			end
			if type(comp) ~= "table" or type(comp.encounter_manager) ~= "table"
				or type(comp.encounter_manager.spawn_enemy) ~= "function" then
				return r1, r2, r3
			end

			local interval = math.max(0.25, tonumber(ei.spawn_interval) or 1.0)
			if not st._hb_k18_downed_init then
				st._hb_k18_downed_init = true
				local amt = math.floor((tonumber(ei.spawn_amount) or 3) + 0.5)
				if amt < 1 then amt = 1 end
				st._hb_k18_downed_left = amt
				st._hb_k18_downed_timer = interval
			end

			local dtv = (type(dt) == "number" and dt > 0) and dt or 0
			if (st._hb_k18_downed_left or 0) > 0 and dtv > 0 then
				st._hb_k18_downed_timer = (st._hb_k18_downed_timer or interval) - dtv
				if st._hb_k18_downed_timer < 0 then
					st._hb_k18_downed_timer = interval
					st._hb_k18_downed_left = st._hb_k18_downed_left - 1

					local enemy_count = C._k18_count_live_enemies(comp.entity_manager)
					local gs = rawget(_G, "GameSettings")
					local max_en = (type(gs) == "table" and tonumber(gs.MAX_NUM_ALLOWED_ENEMIES)) or 16
					if enemy_count + 1 <= max_en then
						local U = rawget(_G, "Unit")
						if type(U) == "table" and type(U.node) == "function"
							and type(U.world_position) == "function" and type(U.world_rotation) == "function" then
							local has_sp = true
							if type(U.has_node) == "function" then
								local ok_hn, hn = pcall(U.has_node, unit, "j_spawner")
								has_sp = (ok_hn and hn == true)
							end
							if has_sp then
								local ok_n, sp_node = pcall(U.node, unit, "j_spawner")
								if ok_n and sp_node ~= nil then
									local ok_p, sp_pos = pcall(U.world_position, unit, sp_node)
									local ok_r, sp_rot = pcall(U.world_rotation, unit, sp_node)
									if ok_p and ok_r and sp_pos ~= nil then
										pcall(comp.encounter_manager.spawn_enemy, comp.encounter_manager,
											ei.spawn_unit_path, sp_pos, sp_rot, nil, { spawn_event = "ifv" })
									end
								end
							end
						end
					end
				end
			end

			return r1, r2, r3
		end

		cls._hb_ctl_elite_ifv_cons = true
		C.log("装上了：CyborgIfvStateConstitution (k18_ifv_downed)", "INFO")
		return true
	end

	-- 4) E121 光能三脚架 / 步行者群体瞬移（illuminate_tripod_states.lua:116,168,218,241-419；enemy_utility.lua:342-361）
	-- 修补原版两处死代码漏洞：
	--   a) EnemyUtility.group_teleport_check_callback：射线未命中地面时漏清 waiting_for_teleport_raycast；
	--   b) IlluminateTripodStateTeleport.on_exit：被打断时漏恢复 shield、navmesh_mover.constant_movement 与瞬移状态标记；
	--   并额外兜底已有三脚架旧回调 0.5s 超时防卡死、恢复计时浮点相等边界（L324-329）。
	C._wrap_k18_tripod_raycast_cb = function(eu)
		if type(eu) ~= "table" or type(eu.group_teleport_check_callback) ~= "function" or rawget(eu, "_hb_ctl_elite_eu_gtcb") then
			return false
		end
		local orig_gtcb = eu.group_teleport_check_callback
		eu.group_teleport_check_callback = function(ctx, ...)
			local inner_cb = orig_gtcb(ctx, ...)
			if type(inner_cb) ~= "function" then
				return inner_cb
			end
			local weak_st = setmetatable({ v = type(ctx) == "table" and ctx.state or nil }, { __mode = "v" })
			return function(hit, pos, dist, norm, actor, ...)
				local r = { pcall(inner_cb, hit, pos, dist, norm, actor, ...) }
				if not hit then
					local st = weak_st.v
					if type(st) == "table" then
						st.can_teleport = false
						st.waiting_for_teleport_raycast = false
					end
				end
				if not r[1] then
					error(r[2], 0)
				end
				return unpack(r, 2, table.maxn(r))
			end
		end
		eu._hb_ctl_elite_eu_gtcb = true
		C.log("装上了：EnemyUtility.group_teleport_check_callback (k18_tripod_tp)", "INFO")
		return true
	end

	C._wrap_k18_tripod_tp_state = function(cls)
		if type(cls) ~= "table" or type(cls.on_exit) ~= "function" or rawget(cls, "_hb_ctl_elite_tripod_tp") then
			return false
		end
		local orig_upd = cls.update
		local orig_exit = cls.on_exit

		if type(orig_upd) == "function" then
			cls.update = function(unit, ctx, dt, comp, ...)
				local st = type(ctx) == "table" and ctx.state or nil
				if type(st) ~= "table" or (not st.waiting_for_teleport_raycast and not st.is_teleporting) then
					if type(st) == "table" and st._hb_k18_tp_wait_t ~= nil then
						st._hb_k18_tp_wait_t = nil
					end
					return orig_upd(unit, ctx, dt, comp, ...)
				end
				local dtv = (type(dt) == "number" and dt > 0) and dt or 0
				if st.waiting_for_teleport_raycast then
					st._hb_k18_tp_wait_t = (st._hb_k18_tp_wait_t or 0) + dtv
					if st._hb_k18_tp_wait_t >= 0.5 then
						st.waiting_for_teleport_raycast = false
						st.can_teleport = false
						st._hb_k18_tp_wait_t = nil
					end
				else
					st._hb_k18_tp_wait_t = nil
				end

				local r1, r2, r3 = orig_upd(unit, ctx, dt, comp, ...)

				-- 兜底原版 L324-329（timer < rec 与 timer > rec 严格不等导致浮点正好相等时卡住）
				if st.new_state == nil and st.is_teleporting and st.has_landed then
					local settings = type(ctx) == "table" and ctx.settings or nil
					local ei = type(settings) == "table" and C._enemy_inner(settings.enemy_info) or nil
					local rec_dur = type(ei) == "table" and tonumber(ei.teleport_recovery) or nil
					if rec_dur and type(st.teleport_recovery_timer) == "number" and st.teleport_recovery_timer >= rec_dur then
						st.is_teleporting = false
						st.is_charging_teleport = false
						st.wanted_speed = ei.movement_speed
						st.wanted_turn_speed = ei.turn_speed
						st.can_teleport = false
						st.teleport_cooldown = ei.teleport_cooldown
						local esm = rawget(_G, "EntityStateMachine")
						local atk = rawget(_G, "IlluminateTripodStateAttack")
						if type(esm) == "table" and type(esm.change_state) == "function" and type(atk) == "table" then
							pcall(esm.change_state, unit, ctx, atk, nil)
						end
					end
				end

				return r1, r2, r3
			end
		end

		cls.on_exit = function(unit, ctx, next_state, comp, ...)
			local st = type(ctx) == "table" and ctx.state or nil
			local was_active = type(st) == "table" and (st.is_charging_teleport == true or st.is_teleporting == true)
			local r = { pcall(orig_exit, unit, ctx, next_state, comp, ...) }

			if type(st) == "table" then
				local hs = st.health_state
				local dead_st = rawget(_G, "IlluminateTripodStateDead")
				local is_dead = (type(hs) == "table" and hs.is_dead == true)
					or (dead_st ~= nil and next_state == dead_st)
				local ea = rawget(_G, "EntityAux")
				if not is_dead and C.unit_alive(unit) and type(ea) == "table" and type(ea.queue_command_master) == "function" then
					-- 修补原版 on_exit 漏恢复 constant_movement 与护盾（被晕/打断时不永久无盾、不移速卡死）
					pcall(ea.queue_command_master, unit, "navmesh_mover", "constant_movement", false)
					local has_sh = true
					if type(ea.has_component) == "function" then
						local ok_hs, yes = pcall(ea.has_component, unit, "shield")
						has_sh = (ok_hs and yes == true)
					end
					if has_sh then
						pcall(ea.queue_command_master, unit, "shield", "set_shield_activated", true)
					end
					if was_active and not (type(hs) == "table" and hs.is_dodging == true) then
						pcall(ea.queue_command_master, unit, "health", "dodge", false)
					end
				end
				st.is_teleporting = false
				st.is_charging_teleport = false
				st.has_landed = false
				st.has_moved = false
				st.waiting_for_teleport_raycast = false
				st.can_teleport = false
				st._hb_k18_tp_wait_t = nil
			end

			if not r[1] then
				error(r[2], 0)
			end
			return unpack(r, 2, table.maxn(r))
		end

		cls._hb_ctl_elite_tripod_tp = true
		C.log("装上了：IlluminateTripodStateTeleport (k18_tripod_tp)", "INFO")
		return true
	end

	-- 地面射线验证（使用与原版 IlluminateTripodStateSetup:40 相同的 "enemy_ground_check" 过滤器）
	C._k18_raycast_ground = function(pw, cx, cy)
		local PW = rawget(_G, "PhysicsWorld")
		if not pw or type(PW) ~= "table" or type(PW.immediate_raycast) ~= "function" then
			return nil
		end
		local from = C._enemy_make_vec3(cx, cy, 50)
		local dir = C._enemy_make_vec3(0, 0, -1)
		local ok, hit, pos, _, _, actor = pcall(PW.immediate_raycast, pw, from, dir, 100, "closest", "collision_filter", "enemy_ground_check")
		if not (ok and hit) then
			return nil
		end
		local xyz = C._k18_read_xyz(pos)
		if not xyz or xyz.z <= -1 or xyz.z >= 1 then
			return nil
		end
		if actor ~= nil then
			local A = rawget(_G, "Actor")
			local U = rawget(_G, "Unit")
			if type(A) == "table" and type(A.unit) == "function" then
				local ok_u, au = pcall(A.unit, actor)
				if ok_u and au ~= nil then
					if not C.unit_alive(au) then
						return nil
					end
					if type(U) == "table" and type(U.has_data) == "function" then
						local ok_d, has_sp = pcall(U.has_data, au, "surface_properties")
						if ok_d and not has_sp then
							return nil
						end
					end
				end
			end
		end
		return xyz
	end

	C._k18_pick_tripod_target = function(pw, ppos)
		if not pw or type(ppos) ~= "table" then return nil end
		for _ = 1, 6 do
			local ang = C._k17_rand() * math.pi * 2.0
			local rad = 6.0 + C._k17_rand() * 6.0
			local cx = (ppos.x or 0) + math.cos(ang) * rad
			local cy = (ppos.y or 0) + math.sin(ang) * rad
			local hit_xyz = C._k18_raycast_ground(pw, cx, cy)
			if hit_xyz then
				return hit_xyz
			end
		end
		return nil
	end

	C._k18_tripod_state_ready = function(unit, st)
		if type(st) ~= "table" then return false end
		local hs = st.health_state
		if type(hs) == "table" and hs.is_dead == true then return false end
		if st.group_teleport_target ~= nil or st.waiting_for_teleport_raycast == true then
			return false
		end
		local cs = st.current_state
		local cname = type(cs) == "table" and cs.name or nil
		if cname ~= "IlluminateTripodStateAttack" and cname ~= "IlluminateTripodStateWander" and cname ~= "IlluminateTripodStateWounded" then
			return false
		end
		local sc = rawget(_G, "StatusComponent")
		if type(sc) == "table" and type(sc.is_status_enabled) == "function" then
			local ok_st, stunned = pcall(sc.is_status_enabled, unit, "stun")
			if ok_st and stunned == true then
				return false
			end
		end
		return true
	end

	C.step_k18_tripod_tp = function(state, now)
		if not C.on("k18_tripod_tp_on", false) then
			if next(C._k18_tripod_tp_cd) ~= nil then
				C._k18_tripod_tp_cd = {}
			end
			return
		end
		local ea = rawget(_G, "EntityAux")
		if type(ea) ~= "table" or type(ea.queue_command_master) ~= "function" then
			return
		end
		local masters = C._enemy_owned_units(state)
		if type(masters) ~= "table" or next(masters) == nil then
			return
		end

		local avs = C.all_alive_avatars(state)
		local players = {}
		for i = 1, #avs do
			local pu = avs[i]
			if pu and not C.is_unit_dead(state, pu) then
				local pp = C._read_unit_pos_tbl(pu)
				if pp then
					players[#players + 1] = pp
				end
			end
		end
		if #players == 0 then
			return
		end

		local pw = C._k18_physics_world(state)
		if not pw then
			return
		end

		local cd = math.floor(C.num("k18_tripod_tp_cd", 6, 4, 15) + 0.5)

		for u, ctx in pairs(masters) do
			if u and C.unit_alive(u) and C.enemy_is_owned(state, u) then
				local ename = C.enemy_name_of(state, u)
				if C.K18_TRIPOD_NAMES[ename] then
					local st = (type(ctx) == "table" and type(ctx.state) == "table") and ctx.state or C.comp_master_state(state, "enemy", u)
					if C._k18_tripod_state_ready(u, st) and (st.target_unit ~= nil or st.patroling ~= true) then
						local go_id = C.enemy_go_id(u)
						local rec = C._k18_tripod_tp_cd[u]
						local last_t = (type(rec) == "table" and (rec.go_id == nil or go_id == nil or rec.go_id == go_id)) and (rec.t or -1000) or -1000
						if (now - last_t) >= cd then
							local tpos = C._read_unit_pos_tbl(u)
							if tpos then
								local best_p, best_d2 = nil, math.huge
								for j = 1, #players do
									local pp = players[j]
									local dx = (tpos.x or 0) - (pp.x or 0)
									local dy = (tpos.y or 0) - (pp.y or 0)
									local d2 = dx * dx + dy * dy
									if d2 < best_d2 then
										best_d2 = d2
										best_p = pp
									end
								end
								if best_p and best_d2 > 225.0 then -- > 15m
									local tp_xyz = C._k18_pick_tripod_target(pw, best_p)
									if tp_xyz then
										C._k18_tripod_tp_cd[u] = { t = now, go_id = go_id }
										pcall(ea.queue_command_master, u, "enemy", "teleport_group", {
											x = tp_xyz.x,
											y = tp_xyz.y,
											z = tp_xyz.z,
										})
										-- 同机主端编队三脚架随行群体瞬移（复刻 illuminate_tripod_states.lua:370-382 偏移 2m，且只对本机主端发命令）
										local grp = st.group_entities
										if type(grp) == "table" then
											for k = 1, #grp do
												local mate = grp[k]
												if mate and mate ~= u and C.unit_alive(mate) and C.enemy_is_owned(state, mate)
													and C.K18_TRIPOD_NAMES[C.enemy_name_of(state, mate)] then
													local m_ctx = masters[mate]
													local m_st = (type(m_ctx) == "table" and type(m_ctx.state) == "table") and m_ctx.state or C.comp_master_state(state, "enemy", mate)
													if C._k18_tripod_state_ready(mate, m_st) then
														local m_gid = C.enemy_go_id(mate)
														local m_rec = C._k18_tripod_tp_cd[mate]
														local m_last = (type(m_rec) == "table" and (m_rec.go_id == nil or m_gid == nil or m_rec.go_id == m_gid)) and (m_rec.t or -1000) or -1000
														if (now - m_last) >= cd then
															local mpos = C._read_unit_pos_tbl(mate)
															local ox, oy = 2.0, 0.0
															if mpos then
																local mdx = (mpos.x or 0) - (tpos.x or 0)
																local mdy = (mpos.y or 0) - (tpos.y or 0)
																local mlen = math.sqrt(mdx * mdx + mdy * mdy)
																if mlen > 1e-4 then
																	ox = (mdx / mlen) * 2.0
																	oy = (mdy / mlen) * 2.0
																end
															end
															local m_xyz = C._k18_raycast_ground(pw, tp_xyz.x + ox, tp_xyz.y + oy) or tp_xyz
															C._k18_tripod_tp_cd[mate] = { t = now, go_id = m_gid }
															pcall(ea.queue_command_master, mate, "enemy", "teleport_group", {
																x = m_xyz.x,
																y = m_xyz.y,
																z = m_xyz.z,
															})
														end
													end
												end
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- 5) E123 追踪混乱球齐射（illuminate_illusionist_states.lua:369-380 与 illuminate_illusionist_assassinate_states.lua:410-422）
	-- 在原版主端 spawn_entity 成功生成第 1 颗球并切回 Attack 态的同一处，用完全相同的原版路径偏开 ±10° 补发 n-1 颗
	C._wrap_k18_orb_salvo = function(cls, mark, atk_name, label)
		if type(cls) ~= "table" or type(cls.update) ~= "function" or rawget(cls, mark) then
			return false
		end
		local orig_upd = cls.update
		-- 原版 Illuminate*StateShoot.update(unit, ctx, dt, comp) 定 4 参（多留一个占位）；不再每帧建 { pcall(...) } 结果表
		cls.update = function(unit, ctx, dt, comp, a5)
			local salvo = math.floor(C.num("k18_orb_salvo", 1, 1, 3) + 0.5)
			if salvo <= 1 then
				return orig_upd(unit, ctx, dt, comp, a5)
			end
			local st = type(ctx) == "table" and ctx.state or nil
			local settings = type(ctx) == "table" and ctx.settings or nil
			local ei = type(settings) == "table" and C._enemy_inner(settings.enemy_info) or nil
			local had_ground = (type(st) == "table" and st.ground_found == true)
			local target_unit = type(st) == "table" and st.target_unit or nil
			local gpos_raw = type(st) == "table" and st.ground_position or nil
			local shoot_unit = type(ei) == "table" and ei.shoot_unit or nil

			local ok_u, r1, r2 = pcall(orig_upd, unit, ctx, dt, comp, a5)
			if not ok_u then
				error(r1, 0)
			end

			local atk_cls = rawget(_G, atk_name)
			if had_ground and type(st) == "table" and atk_cls ~= nil and st.new_state == atk_cls
				and target_unit ~= nil and type(shoot_unit) == "string" and C.unit_alive(unit)
				and type(comp) == "table" and type(comp.entity_spawner) == "table"
				and type(comp.entity_spawner.spawn_entity) == "function" then
				local ea = rawget(_G, "EntityAux")
				if type(ea) == "table" and type(ea.queue_command_master) == "function" then
					local gp = C._k18_read_xyz(gpos_raw)
					local cp = C._read_unit_pos_tbl(unit) or gp
					if gp and cp then
						local h_above, max_vel = 1.0, 8.0
						local lsm = rawget(_G, "LuaSettingsManager")
						if type(lsm) == "table" and type(lsm.get_settings_by_unit_path) == "function" then
							local ok_s, cfg = pcall(lsm.get_settings_by_unit_path, lsm, shoot_unit)
							cfg = ok_s and C._enemy_inner(cfg) or nil
							local hi = type(cfg) == "table" and C._enemy_inner(cfg.homing_info) or nil
							if type(hi) == "table" then
								if tonumber(hi.height_above_ground) then h_above = tonumber(hi.height_above_ground) end
								if tonumber(hi.max_velocity) then max_vel = tonumber(hi.max_velocity) end
							end
						end
						local dx = gp.x - cp.x
						local dy = gp.y - cp.y
						local len = math.sqrt(dx * dx + dy * dy)
						if len < 1e-4 then
							dx, dy, len = 3.0, 0.0, 3.0
						end
						local angles = (salvo >= 3) and { math.rad(-10), math.rad(10) } or { math.rad(10) }
						local init_spd = math.min(max_vel * 0.35, 3.0)
						for i = 1, #angles do
							local ang = angles[i]
							local ca, sa = math.cos(ang), math.sin(ang)
							local rx = dx * ca - dy * sa
							local ry = dx * sa + dy * ca
							local spawn_vec = C._enemy_make_vec3(cp.x + rx, cp.y + ry, gp.z + h_above)
							local ok_sp, orb = pcall(comp.entity_spawner.spawn_entity, comp.entity_spawner, shoot_unit, spawn_vec)
							if ok_sp and orb ~= nil then
								pcall(ea.queue_command_master, orb, "homing", "set_target_unit", target_unit)
								pcall(ea.queue_command_master, orb, "explosive", "arm")
								pcall(ea.queue_command_master, orb, "homing", "set_velocity", {
									x = (rx / len) * init_spd,
									y = (ry / len) * init_spd,
									z = 0,
								})
							end
						end
					end
				end
			end

			return r1, r2
		end
		cls[mark] = true
		C.log("装上了：" .. label, "INFO")
		return true
	end

	-- ============================================================ 生命周期、幂等补装与清理
	C.install_elite_hooks = function()
		local hc = rawget(_G, "HealthComponent")
		local sc = rawget(_G, "ShieldComponent")
		C._wrap_elite_hc_cs(hc)
		C._wrap_elite_thorns_calc(hc, "_hb_ctl_elite_hc_calc", "health", "HealthComponent.calculate_damage (k17_thorns)")
		C._wrap_elite_thorns_calc(sc, "_hb_ctl_elite_sc_calc", "shield", "ShieldComponent.calculate_damage (k17_thorns)")
		-- K18 挂钩幂等补装
		C._wrap_k18_dog_rush(rawget(_G, "CyborgDogStateRush"))
		C._wrap_k18_ifv_constitution(rawget(_G, "CyborgIfvStateConstitution"))
		C._wrap_k18_tripod_raycast_cb(rawget(_G, "EnemyUtility"))
		C._wrap_k18_tripod_tp_state(rawget(_G, "IlluminateTripodStateTeleport"))
		C._wrap_k18_orb_salvo(rawget(_G, "IlluminateIllusionistStateShoot"),
			"_hb_ctl_elite_ill_shoot", "IlluminateIllusionistStateAttack",
			"IlluminateIllusionistStateShoot.update (k18_orb_salvo)")
		C._wrap_k18_orb_salvo(rawget(_G, "IlluminateIllusionistAssassinateStateShoot"),
			"_hb_ctl_elite_ill_ass_shoot", "IlluminateIllusionistAssassinateStateAttack",
			"IlluminateIllusionistAssassinateStateShoot.update (k18_orb_salvo)")
	end

	C._prune_elite_caches = function(now)
		for u, rec in pairs(C._k17_grow_level) do
			if not C.unit_alive(u) or (now - (rec.seen_t or 0)) >= 300 then
				C._k17_grow_level[u] = nil
			end
		end
		for u, rec in pairs(C._k17_revenge_until) do
			if not C.unit_alive(u) or now >= (rec.until_t or 0) then
				C._k17_revenge_until[u] = nil
			end
		end
		for u, rec in pairs(C._k17_champ_marked) do
			if not C.unit_alive(u) or (now - (rec.seen_t or 0)) >= 300 then
				C._k17_champ_marked[u] = nil
			end
		end
		for u, rec in pairs(C._k17_affix_marked) do
			if not C.unit_alive(u) or (now - (rec.seen_t or 0)) >= 300 then
				C._k17_affix_marked[u] = nil
			end
		end
		for u, t0 in pairs(C._k17_thorns_cd) do
			if not C.unit_alive(u) or (now - (t0 or 0)) >= 60 then
				C._k17_thorns_cd[u] = nil
			end
		end
		for u, rec in pairs(C._k17_escort_done) do
			if not C.unit_alive(u) or (now - (rec.t or 0)) >= 300 then
				C._k17_escort_done[u] = nil
			end
		end
		for u, rec in pairs(C._k17_boss_called) do
			if not C.unit_alive(u) or (now - (rec.seen_t or 0)) >= 300 then
				C._k17_boss_called[u] = nil
			end
		end
		for u, rec in pairs(C._k18_tripod_tp_cd) do
			if not C.unit_alive(u) or (now - (rec.t or 0)) >= 120 then
				C._k18_tripod_tp_cd[u] = nil
			end
		end
	end

	C.reset_elite = function(in_exit)
		C._k17_grow_level = {}
		C._k17_frenzy = { acc = 0, rem = 0, period = 0 }
		C._k17_revenge_until = {}
		C._k17_aura_covered = {}
		C._k17_aura_leaders = {}
		C._k17_aura_acc = 0.3
		C._k17_champ_marked = {}
		C._k17_affix_marked = {}
		C._k17_thorns_cd = {}
		C._elite_in_cs = 0
		C._k17_escort_done = {}
		C._k17_boss_called = {}
		C._k17_rt_acc = 0.25
		C._k17_rt_dt = 0
		C._k17_ring_acc = 0.5
		C._k17_prune_acc = 0
		C._k18_tripod_tp_cd = {}
		C._k17_champ_loot_last_t = nil
		C._k17_champ_loot_spots = {}
	end

	C.tick_elite = function(state, dt)
		if not C._hooks_due or C._hooks_due("elite", dt) then
			C.install_elite_hooks()
		end
		if C._idle_skip and C._idle_skip("elite") then return end
		local dtv = (type(dt) == "number" and dt > 0) and dt or 0
		local now = C.now_sec()

		-- 关闭时即时清空状态表（电平触发）
		if not C._k17_grow_enabled() and next(C._k17_grow_level) ~= nil then
			C._k17_grow_level = {}
		end
		local rev = tostring(C.p("k17_revenge", "off"))
		if rev ~= "any" and rev ~= "heavy" and next(C._k17_revenge_until) ~= nil then
			C._k17_revenge_until = {}
		end
		if math.floor(C.num("k17_champ_pct", 0, 0, 30) + 0.5) <= 0 and next(C._k17_champ_marked) ~= nil then
			C._k17_champ_marked = {}
		end
		if math.floor(C.num("k17_affix_n", 0, 0, 2) + 0.5) <= 0 and next(C._k17_affix_marked) ~= nil then
			C._k17_affix_marked = {}
		end
		if not C.on("k18_tripod_tp_on", false) and next(C._k18_tripod_tp_cd) ~= nil then
			C._k18_tripod_tp_cd = {}
		end

		pcall(C.step_k17_frenzy, state, dtv)
		pcall(C.step_k17_aura_scan, state, dtv)

		C._k17_rt_dt = (C._k17_rt_dt or 0) + dtv
		C._k17_rt_acc = (C._k17_rt_acc or 0.25) + dtv
		if C._k17_rt_acc >= 0.25 then
			local step_dt = C._k17_rt_dt
			C._k17_rt_dt = 0
			C._k17_rt_acc = C._k17_rt_acc - 0.25
			if C._k17_rt_acc >= 0.25 then C._k17_rt_acc = 0 end
			pcall(C.step_k17_regen, state, step_dt)
			pcall(C.step_k17_boss_call, state, now)
			pcall(C.step_k18_tripod_tp, state, now)
		end

		pcall(C.step_k17_rings, state, dtv)

		C._k17_prune_acc = (C._k17_prune_acc or 0) + dtv
		if C._k17_prune_acc >= 5.0 then
			C._k17_prune_acc = 0
			pcall(C._prune_elite_caches, now)
		end
	end

	bus.on_tick("controls_elite", C.tick_elite)
	bus.on_reset("controls_elite", C.reset_elite)
	end
end
