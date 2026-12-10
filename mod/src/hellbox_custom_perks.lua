-- HellBox 话题 C：自定义天赋执行引擎（28 条词条积木，按人独立生效、联机主从双端同步）与平台武器改造（C.add_weapon_layer_contrib）。
-- 拼接进 character_state_machine，位于 better_loadout_menu.lua / better_perks.lua / better_gear.lua 之后。
-- 严禁顶层 return、严禁顶层 local。
do
	local bus = rawget(_G, "HellBoxBus")
	local C = rawget(_G, "HellBoxControls")
	local BL = rawget(_G, "BetterLoadout")
	if type(bus) == "table" and type(bus.on_tick) == "function"
		and type(C) == "table" and type(C.p) == "function"
		and type(BL) == "table" and type(BL.get_custom_perks) == "function" then

		local CP = HellBoxCustomPerks or {}
		HellBoxCustomPerks = CP

		CP.version = 1
		CP._err_counts = CP._err_counts or {}
		CP._hooks_done = CP._hooks_done or {}
		CP._vamp_cd = CP._vamp_cd or {}
		CP._kill_heal_cd = CP._kill_heal_cd or {}
		CP._elem_cd = CP._elem_cd or {}
		CP._trig_cache = CP._trig_cache or {}
		CP._dive_seq = CP._dive_seq or {}
		CP._prev_stam = CP._prev_stam or {}
		CP._cloak = CP._cloak or {}
		CP._cloak_boost = CP._cloak_boost or {}
		CP._spawn_done = CP._spawn_done or {}
		CP._wep_cache_raw = nil
		CP._wep_cache_tbl = {}

		-- 发射器/C4 关联抛射物映射（伤害、穿甲、爆炸范围同步联动）
		local LINKED_PROJS = {
			wep_grenadelauncher_01 = { "equipment_impact_grenade_02", "equipment_impact_grenade_incendiary" },
			wep_mortar_01 = { "equipment_impact_grenade_03", "equipment_impact_grenade_toxic" },
			wep_missile_launcher_01 = { "gameobject_homing_missile_01", "gameobject_homing_missile_02" },
			wep_satchelcharge_01 = { "equipment_satchelcharge_01", "equipment_satchelcharge_02" },
		}

		local NO_RESERVE_WEPS = {
			wep_law_01 = true,
			wep_mg_02 = true,
			wep_repairtool_01 = true,
		}

		local NO_MAG_WEPS = {
			wep_law_01 = true,
			wep_satchelcharge_01 = true,
			wep_repairtool_01 = true,
		}

		local ELEM_TPL = {
			burn = "small_burn",
			poison = "poison_damage",
			frost = "flashbang_slow",
			stun = "bullet_stun",
		}

		local function shallow_copy(tbl)
			local out = {}
			if type(tbl) == "table" then
				for k, v in pairs(tbl) do out[k] = v end
			end
			return out
		end

		local function with_temp_overrides(items, fn, ...)
			if type(items) ~= "table" or #items == 0 then
				return fn(...)
			end
			if type(C.with_multi_overrides) == "function" then
				return C.with_multi_overrides(items, fn, ...)
			end
			local saved = {}
			for i = 1, #items do
				local it = items[i]
				local t = it.tbl
				local s = {}
				for k, v in pairs(it.overrides) do
					s[k] = t[k]
					t[k] = v
				end
				saved[i] = { tbl = t, prev = s, ov = it.overrides }
			end
			local res = { pcall(fn, ...) }
			for i = #saved, 1, -1 do
				local rec = saved[i]
				for k in pairs(rec.ov) do
					rec.tbl[k] = rec.prev[k]
				end
			end
			if not res[1] then error(res[2], 0) end
			return unpack(res, 2, table.maxn(res))
		end

		local function apply_status_safe(state, target, tpl_name, owner)
			if not target or not C.unit_alive(target) or type(tpl_name) ~= "string" or tpl_name == "" then
				return false
			end
			local ea = rawget(_G, "EntityAux")
			if type(ea) ~= "table" then return false end
			if type(ea.has_component) == "function" then
				local ok_h, has = pcall(ea.has_component, target, "status")
				if not (ok_h and has) then return false end
			end
			local is_master = false
			if type(ea.has_component_master) == "function" then
				local ok_m, hm = pcall(ea.has_component_master, target, "status")
				is_master = (ok_m and hm == true)
			elseif type(ea.owned) == "function" then
				local ok_o, ow = pcall(ea.owned, target)
				is_master = (ok_o and ow == true)
			end
			if is_master then
				if type(ea.queue_command_master) == "function" then
					local ok_q = pcall(ea.queue_command_master, target, "status", "add_status", {
						status_effect = tpl_name,
						attacker_unit = owner,
						owner_unit = owner,
					})
					return ok_q == true
				end
				return false
			end
			local em = type(state) == "table" and state.entity_manager or nil
			local sc = type(em) == "table" and type(em.components) == "table" and em.components.status or nil
			if type(sc) == "table" and type(sc.trigger_rpc_event_to) == "function" and type(ea.owner) == "function" then
				local ok_o, owner_peer = pcall(ea.owner, target)
				if ok_o and owner_peer ~= nil then
					local ok_r = pcall(sc.trigger_rpc_event_to, sc, owner_peer, "rpc_add_status_request", target, tpl_name, owner, owner)
					return ok_r == true
				end
			end
			return false
		end

		local function cp_log(msg, level)
			local fn = rawget(_G, "HellBoxLog")
			if type(fn) == "function" then
				pcall(fn, "custom_perks", tostring(msg), level or "INFO")
			end
		end

		local function log_once_err(tag, err)
			local n = (CP._err_counts[tag] or 0) + 1
			CP._err_counts[tag] = n
			if n <= 3 then
				cp_log(string.format("[%s] #%d: %s", tostring(tag), n, tostring(err)), "ERROR")
			end
		end

		local function clamp(v, lo, hi)
			if v < lo then return lo end
			if v > hi then return hi end
			return v
		end

		local function is_in_state(st, want_name)
			if st == nil or type(want_name) ~= "string" then return false end
			local g = rawget(_G, want_name)
			if g ~= nil and st == g then return true end
			return type(st) == "table" and st.name == want_name
		end

		local function unit_pos(u)
			if not u or not C.unit_alive(u) then return nil end
			local U = rawget(_G, "Unit")
			if type(U) ~= "table" or type(U.world_position) ~= "function" then return nil end
			local ok, p = pcall(U.world_position, u, 0)
			return ok and p or nil
		end

		local function dist_sq_2d(p1, p2)
			if not p1 or not p2 then return math.huge end
			local dx = (p1.x or 0) - (p2.x or 0)
			local dy = (p1.y or 0) - (p2.y or 0)
			return dx * dx + dy * dy
		end

		-- 获取指定潜兵当前生效的自定义天赋词条表（普通房间/关闭 HellBox/试炼场一律返回 nil）
		function CP.get_unit_affixes(unit, state)
			if not unit or not C.unit_alive(unit) then return nil, nil end
			if not BL.has_custom_perks_game() then return nil, nil end
			local pk = BL.get_unit_perk(unit, state)
			if type(pk) ~= "string" or not BL.is_custom_perk_name(pk) then
				return nil, nil
			end
			local _, cmap = BL.get_custom_perks()
			local def = cmap[pk]
			if type(def) ~= "table" or type(def.affixes) ~= "table" then
				return nil, nil
			end
			return def.affixes, pk
		end

		-- 安全回血工具（本机走 set_protected，远端权威角色走原版 rpc_heal_request，倒地/死亡绝不拉血）
		local function safe_heal_unit(state, u, amount)
			if not u or not C.unit_alive(u) or type(amount) ~= "number" or amount <= 0 then return false end
			if C.is_unit_downed(state, u) or C.is_unit_dead(state, u) then return false end
			local em = type(state) == "table" and state.entity_manager or nil
			local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
			local m_hs = C.health_master_state(state, u)
			if type(m_hs) == "table" then
				local cur = tonumber(m_hs.hitpoints_real) or tonumber(m_hs.hitpoints)
				local mx = tonumber(m_hs.max_hitpoints) or 100
				if not cur or cur <= 0 or cur >= mx - 0.5 then return false end
				local new_hp = math.min(mx, cur + amount)
				if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
					pcall(hcomp.set_protected, hcomp, m_hs, "hitpoints_real", new_hp)
				else
					m_hs.hitpoints_real = new_hp
				end
				m_hs.hitpoints = math.ceil(new_hp)
				m_hs.dirty = true
				return true
			end
			-- 联机跨端兜底：敌军权威端在队友机器上、攻击者角色是远端 slave 时，通过原版 rpc_heal_request 给角色权威端增量回血
			local cur, mx, dead, downed = C.get_hp_numbers(state, u)
			if dead or downed or not cur or cur <= 0 or not mx or cur >= mx - 0.5 then return false end
			local ea = rawget(_G, "EntityAux")
			if type(hcomp) == "table" and type(hcomp.trigger_rpc_event_to) == "function"
				and type(ea) == "table" and type(ea.owner) == "function" then
				local ok_o, owner_peer = pcall(ea.owner, u)
				if ok_o and owner_peer ~= nil then
					local heal_int = clamp(math.floor(amount + 0.5), 1, 30000)
					local ok_r = pcall(hcomp.trigger_rpc_event_to, hcomp, owner_peer, "rpc_heal_request", u, heal_int)
					return ok_r == true
				end
			end
			return false
		end

		-- 解析伤害来源的真实潜兵拥有者 + 伤害分类（weapon / melee / red_strat / green_strat）
		local function resolve_attacker_owner(state, data)
			if type(data) ~= "table" then return nil, nil end
			local atk = data.attacker_unit or data.owner_unit or data.unit
			if not atk then return nil, nil end
			local atk_alive = C.unit_alive(atk)

			-- 1) 直接是玩家单位（如近战 / 自身）
			if atk_alive and C.is_player(atk) then
				local kind = (data.damage_type == "melee" or data.is_melee == true) and "melee" or "weapon"
				return atk, kind
			end

			-- 2) 优先从组件状态查 owner_unit / attacker_unit（仅在 atk 仍存活时查，防止已销毁的毒枪/投掷物遗留 DoT 读死指针）
			local owner = nil
			local kind = "weapon"
			local ea = rawget(_G, "EntityAux")
			if atk_alive and type(ea) == "table" and type(ea.state) == "function" then
				for _, comp in ipairs({ "weapon", "firearm", "beamweapon", "arcweapon", "flameweapon", "launcher", "melee" }) do
					local ok, ws = pcall(ea.state, atk, comp)
					if ok and type(ws) == "table" and ws.owner_unit and C.unit_alive(ws.owner_unit) and C.is_player(ws.owner_unit) then
						owner = ws.owner_unit
						kind = (comp == "melee" or data.damage_type == "melee") and "melee" or "weapon"
						break
					end
				end
				if not owner then
					for _, comp in ipairs({ "turret", "tesla", "mine", "explosive", "stratagem", "airstrike", "artillery", "napalmstrike", "targeted_strike", "homing" }) do
						local ok, st = pcall(ea.state, atk, comp)
						if ok and type(st) == "table" then
							local o = st.owner_unit or st.attacker_unit
							if o and C.unit_alive(o) and C.is_player(o) then
								owner = o
								if comp == "turret" or comp == "tesla" or comp == "mine" then
									kind = "green_strat"
								elseif comp == "airstrike" or comp == "artillery" or comp == "napalmstrike" or comp == "targeted_strike" then
									kind = "red_strat"
								elseif type(st.stratagem_info) == "table" then
									if st.stratagem_info.stratagem_type == "offensive" then
										kind = "red_strat"
									elseif st.stratagem_info.stratagem_type == "defensive" then
										kind = "green_strat"
									end
								end
								break
							end
						end
					end
				end
			end

			-- 3) 兜底：若 data.owner_unit 直接是玩家，按单位设置路径分辨红/绿战备（严禁对已销毁 atk 调用 C++ Unit.get_data）
			if not owner and data.owner_unit and C.unit_alive(data.owner_unit) and C.is_player(data.owner_unit) then
				owner = data.owner_unit
				local U = rawget(_G, "Unit")
				local sp = (atk_alive and type(U) == "table" and type(U.get_data) == "function")
					and select(2, pcall(U.get_data, atk, "settings_path")) or ""
				if type(sp) == "string" then
					if sp:find("turret") or sp:find("tesla") or sp:find("mine") then
						kind = "green_strat"
					elseif sp:find("airstrike") or sp:find("artillery") or sp:find("orbital") or sp:find("barrage") or sp:find("shredder") or sp:find("strike") then
						kind = "red_strat"
					end
				end
			end

			-- 严判阵营：绝不把敌军单位误认为玩家炮台/武器
			if owner and atk_alive and C.is_enemy(atk) then
				return nil, nil
			end
			return owner, kind
		end

		-- 检查编队距离条件（buddy: 10m 内有存活队友；lone: 15m 外无存活队友且局内至少 2 名存活玩家）
		local function check_proximity(state, unit, mode)
			if mode ~= "buddy_dmg" and mode ~= "buddy_dr" and mode ~= "lone_dmg" and mode ~= "lone_dr" then
				return false
			end
			local p0 = unit_pos(unit)
			if not p0 then return false end
			local avatars = C.all_alive_avatars(state)
			local others = 0
			local min_d2 = math.huge
			for _, u2 in ipairs(avatars) do
				if u2 ~= unit and not C.is_unit_dead(state, u2) then
					others = others + 1
					local d2 = dist_sq_2d(p0, unit_pos(u2))
					if d2 < min_d2 then min_d2 = d2 end
				end
			end
			if others < 1 then
				return false
			end
			if mode == "buddy_dmg" or mode == "buddy_dr" then
				return min_d2 <= 100.0 -- 10m^2
			end
			return min_d2 > 225.0 -- 15m^2
		end

		-- 检查玩家是否处于己方绿色战备或进行中阵地任务目标 30m 范围内（复刻阵地核心范围逻辑）
		local function is_in_fortress_zone(state, unit)
			local p0 = unit_pos(unit)
			if not p0 then return false end
			local R2 = 900.0 -- 30m^2

			-- 1) 若 BetterPerks 已追踪绿战备归属表，优先复查
			local bp = rawget(_G, "BetterPerks")
			if type(bp) == "table" and type(bp.green_units) == "table" then
				for gu, ginfo in pairs(bp.green_units) do
					if gu and C.unit_alive(gu) then
						local own = type(ginfo) == "table" and ginfo.owner or ginfo
						if own == unit then
							if dist_sq_2d(p0, unit_pos(gu)) <= R2 then return true end
						end
					end
				end
			end

			local em = type(state) == "table" and state.entity_manager or nil
			local groups = type(em) == "table" and em.component_groups or nil
			if type(groups) ~= "table" then return false end

			-- 2) 扫描己方绿战备组件（炮台/电塔/地雷/干扰信标等）
			for _, gname in ipairs({ "turret", "tesla", "mine", "distractor", "stratagem" }) do
				local grp = groups[gname]
				if type(grp) == "table" then
					for _, side in ipairs({ "master", "slave" }) do
						local tbl = grp[side]
						if type(tbl) == "table" then
							for gu, ctx in pairs(tbl) do
								local st = type(ctx) == "table" and ctx.state or nil
								if gu and C.unit_alive(gu) and type(st) == "table" then
									local own = st.owner_unit or st.attacker_unit
									local ok_green = (gname ~= "stratagem")
										or (type(st.stratagem_info) == "table" and st.stratagem_info.stratagem_type == "defensive")
									if ok_green and own == unit and dist_sq_2d(p0, unit_pos(gu)) <= R2 then
										return true
									end
								end
							end
						end
					end
				end
			end

			-- 3) 扫描进行中的守卫/互动阵地/护送列车目标（排除人质护送）
			for _, oname in ipairs({ "objective_defend_object", "objective_interact_object", "objective_convoy" }) do
				local grp = groups[oname]
				if type(grp) == "table" then
					for _, side in ipairs({ "master", "slave" }) do
						local tbl = grp[side]
						if type(tbl) == "table" then
							for ou, ctx in pairs(tbl) do
								local st = type(ctx) == "table" and ctx.state or nil
								if ou and C.unit_alive(ou) and type(st) == "table" and st.mission_state == "pending" then
									local tgt = (st.defend_unit and C.unit_alive(st.defend_unit)) and st.defend_unit or ou
									if dist_sq_2d(p0, unit_pos(tgt)) <= R2 then
										return true
									end
								end
							end
						end
					end
				end
			end
			return false
		end

		-- 检查玩家是否处于站定瞄准（架枪）状态
		local function is_bipod_aiming(state, unit)
			local cs = C.comp_master_state(state, "character", unit) or C.comp_slave_state(state, "character", unit)
			if type(cs) ~= "table" then return false end
			if C.is_unit_downed(state, unit) or C.is_unit_dead(state, unit) then return false end
			local sname = type(C.state_name) == "function" and C.state_name(cs.current_state) or (type(cs.current_state) == "table" and cs.current_state.name) or ""
			if type(C.BIPOD_FORBIDDEN_STATES) == "table" and C.BIPOD_FORBIDDEN_STATES[sname] then
				return false
			end
			local aiming = (sname == "CharacterStateAim" or sname == "CharacterStateAimFire" or cs.aiming == true)
			if not aiming then return false end
			if type(C.is_player_still) == "function" then
				return C.is_player_still(state, unit, cs) == true
			end
			return true
		end

		-- 统一判定天赋的「武器改造触发条件」当前是否激活（带 0.15s 轻量缓存）
		function CP.is_weapon_trigger_active(state, unit, aff)
			if type(aff) ~= "table" or not unit or not C.unit_alive(unit) then return false end
			local trig = aff.wep_trigger or "always"
			if trig == "always" or trig == "" then return true end
			if trig == "low_hp" then
				local hp, max_hp, dead, downed = C.get_hp_numbers(state, unit)
				return (not dead) and (not downed) and hp ~= nil and max_hp ~= nil and max_hp > 0 and (hp / max_hp) < 0.50
			end
			if trig == "bipod" then
				return is_bipod_aiming(state, unit)
			end
			local now = C.now_sec()
			local rec = CP._trig_cache[unit]
			if type(rec) == "table" and rec.mode == trig and (now - rec.t) < 0.15 then
				return rec.val
			end
			local val = false
			if trig == "fortress" then
				val = is_in_fortress_zone(state, unit)
			elseif trig == "buddy" then
				val = check_proximity(state, unit, "buddy_dmg")
			elseif trig == "lone" then
				val = check_proximity(state, unit, "lone_dmg")
			end
			CP._trig_cache[unit] = { mode = trig, t = now, val = val }
			return val
		end

		-- ============================================================ 1. HellBoxBus 总线贡献者（HP / Speed / Damage）
		bus.add("hp", "hb_custom_perks", function(state, unit)
			if not C.is_player(unit) then return 1.0 end
			local aff = CP.get_unit_affixes(unit, state)
			if type(aff) == "table" and type(aff.hp_mult) == "number" then
				return clamp(aff.hp_mult, 0.4, 3.0)
			end
			return 1.0
		end, function()
			return BL.has_custom_perks_game()
		end)

		bus.add("speed", "hb_custom_perks", function(state, unit)
			if not C.is_player(unit) then return 1.0 end
			local aff = CP.get_unit_affixes(unit, state)
			if type(aff) == "table" and type(aff.speed_mult) == "number" then
				-- 严守 1.5x 上限避开原版 >1.6x 动画滑步
				return clamp(aff.speed_mult, 0.7, 1.5)
			end
			return 1.0
		end, function()
			return BL.has_custom_perks_game()
		end)

		bus.add("damage", "hb_custom_perks", function(state, victim, data, comp)
			local mult = 1.0

			-- A) 受击端（同时覆盖 health 与 shield，避开 VIP 坑 #7）
			if victim and C.is_player(victim) then
				local vaff = CP.get_unit_affixes(victim, state)
				if type(vaff) == "table" then
					if vaff.dive_invuln == true then
						local cs = C.comp_master_state(state, "character", victim) or C.comp_slave_state(state, "character", victim)
						if type(cs) == "table" and is_in_state(cs.current_state, "CharacterStateDodge") then
							return 0.0
						end
					end
					if type(vaff.dmg_in_mult) == "number" and math.abs(vaff.dmg_in_mult - 1.0) > 1e-4 then
						mult = mult * clamp(vaff.dmg_in_mult, 0.4, 2.5)
					end
					if vaff.proximity_mode == "buddy_dr" and check_proximity(state, victim, "buddy_dr") then
						mult = mult * 0.80
					elseif vaff.proximity_mode == "lone_dr" and check_proximity(state, victim, "lone_dr") then
						mult = mult * 0.75
					end
					-- 受击破隐
					if vaff.stealth_cloak == true then
						CP._cloak[victim] = { combat_at = C.now_sec(), cloaked = false }
					end
				end
			end

			-- B) 攻击端（按真实归属玩家独立计算）
			local owner, kind = resolve_attacker_owner(state, data)
			if owner and owner ~= victim then
				local aaff = CP.get_unit_affixes(owner, state)
				if type(aaff) == "table" then
					if kind == "weapon" then
						if type(aaff.dmg_out_mult) == "number" and math.abs(aaff.dmg_out_mult - 1.0) > 1e-4 then
							mult = mult * clamp(aaff.dmg_out_mult, 0.4, 3.0)
						end
						if type(aaff.crit_dmg_mult) == "number" and math.abs(aaff.crit_dmg_mult - 1.0) > 1e-4
							and type(data) == "table" and (data.is_crit == true or data.critical == true) then
							mult = mult * clamp(aaff.crit_dmg_mult, 0.5, 3.0)
						end
					elseif kind == "melee" then
						if type(aaff.melee_dmg_mult) == "number" and math.abs(aaff.melee_dmg_mult - 1.0) > 1e-4 then
							mult = mult * clamp(aaff.melee_dmg_mult, 0.5, 4.0)
						end
					elseif kind == "red_strat" then
						if type(aaff.red_strat_dmg) == "number" and math.abs(aaff.red_strat_dmg - 1.0) > 1e-4 then
							mult = mult * clamp(aaff.red_strat_dmg, 0.5, 2.5)
						end
					elseif kind == "green_strat" then
						if type(aaff.green_turret_dmg) == "number" and math.abs(aaff.green_turret_dmg - 1.0) > 1e-4 then
							mult = mult * clamp(aaff.green_turret_dmg, 0.5, 2.5)
						end
					end

					-- 残血狂暴（倒地归零）
					if type(aaff.low_hp_berserk) == "number" and aaff.low_hp_berserk > 0 then
						local hp, max_hp, dead, downed = C.get_hp_numbers(state, owner)
						if hp and max_hp and max_hp > 0 and not dead and not downed then
							local miss = clamp(1.0 - (hp / max_hp), 0.0, 1.0)
							mult = mult * (1.0 + miss * (clamp(aaff.low_hp_berserk, 0, 150) / 100.0))
						end
					end

					-- 编队距离增伤
					if aaff.proximity_mode == "buddy_dmg" and check_proximity(state, owner, "buddy_dmg") then
						mult = mult * 1.25
					elseif aaff.proximity_mode == "lone_dmg" and check_proximity(state, owner, "lone_dmg") then
						mult = mult * 1.30
					end

					-- 拾荒成长（每样本 +N%，上限 +150%）
					if type(aaff.sample_dmg_pct) == "number" and aaff.sample_dmg_pct > 0 then
						local picked = bus.samples(state)
						if picked > 0 then
							local bonus = math.min(1.50, picked * (clamp(aaff.sample_dmg_pct, 0, 15) / 100.0))
							mult = mult * (1.0 + bonus)
						end
					end

					-- 静默协议破隐前 1.5s 枪械伤害 ×2
					if aaff.stealth_cloak == true and (kind == "weapon" or kind == "melee") then
						local now = C.now_sec()
						local rec = CP._cloak[owner]
						if type(rec) == "table" and rec.cloaked then
							rec.cloaked = false
							rec.combat_at = now
							CP._cloak_boost[owner] = now + 1.5
						elseif type(rec) == "table" then
							rec.combat_at = now
						end
						local until_t = CP._cloak_boost[owner]
						if until_t and now <= until_t then
							mult = mult * 2.0
						end
					end
				end
			end

			return mult
		end, function()
			return BL.has_custom_perks_game()
		end)

		-- ============================================================ 2. 出生初始化（满备弹 / 手雷上限 / 战备冷却倍率）
		local function apply_full_reserve_for_unit(state, unit)
			local inv = C.comp_master_state(state, "inventory", unit)
			if type(inv) ~= "table" then return end
			local slots = { inv.primary_weapon, inv.sidearm_weapon, inv.support_weapon }
			for _, w in ipairs(slots) do
				if w and C.unit_alive(w) then
					local ea = rawget(_G, "EntityAux")
					if type(ea) == "table" and type(ea.state_master) == "function" then
						for _, comp in ipairs({ "firearm", "launcher", "flameweapon", "beamweapon" }) do
							local ok_h, has = pcall(ea.has_component_master, w, comp)
							if ok_h and has then
								local ok_s, ws = pcall(ea.state_master, w, comp)
								if ok_s and type(ws) == "table" and type(ws.magazines_max) == "number" and ws.magazines_max > 0 then
									local cap = (comp == "launcher") and 15 or 99
									local target = math.min(cap, math.floor(ws.magazines_max + 0.5))
									if (tonumber(ws.magazines) or 0) < target then
										local em = type(state) == "table" and state.entity_manager or nil
										local wcomp = type(em) == "table" and type(em.components) == "table" and em.components[comp] or nil
										if type(wcomp) == "table" and type(wcomp.set_protected) == "function" then
											pcall(wcomp.set_protected, wcomp, ws, "magazines", target)
										else
											ws.magazines = target
										end
										ws.dirty = true
									end
								end
								break
							end
						end
					end
				end
			end
		end

		local function apply_grenade_bonus_for_unit(state, unit, delta)
			local inv = C.comp_master_state(state, "inventory", unit)
			if type(inv) ~= "table" then return end
			local base_max = inv._hb_cp_gmax_orig
			if base_max == nil then
				base_max = tonumber(inv.max_grenades) or tonumber(inv.num_grenades) or 2
				inv._hb_cp_gmax_orig = base_max
			end
			local want_max = clamp(math.floor(base_max + delta + 0.5), 0, 15)
			inv.max_grenades = want_max
			local em = type(state) == "table" and state.entity_manager or nil
			local icomp = type(em) == "table" and type(em.components) == "table" and em.components.inventory or nil
			if type(icomp) == "table" and type(icomp.set_protected) == "function" then
				pcall(icomp.set_protected, icomp, inv, "num_grenades", want_max)
			else
				inv.num_grenades = want_max
			end
			inv.dirty = true
		end

		function CP.on_unit_spawned(unit, perk_name, state, player_entry)
			if not unit or not C.unit_alive(unit) then return end
			local _, cmap = BL.get_custom_perks()
			local def = cmap[perk_name]
			if type(def) ~= "table" or type(def.affixes) ~= "table" then return end
			local aff = def.affixes
			CP._spawn_done[unit] = true

			if aff.start_full_ammo == true then
				pcall(apply_full_reserve_for_unit, state, unit)
			end
			if type(aff.grenade_bonus) == "number" and aff.grenade_bonus ~= 0 then
				pcall(apply_grenade_bonus_for_unit, state, unit, clamp(aff.grenade_bonus, -2, 4))
			end
			if aff.stealth_cloak == true then
				CP._cloak[unit] = { combat_at = C.now_sec() - 4.0, cloaked = false }
			end
		end

		-- ============================================================ 3. 组件钩子（幂等补装）
		local function ensure_hooks()
			-- 3.1 免疫击倒（CharacterComponent.command_master + StatusSettings.knockdown.activate_master）
			local cc = rawget(_G, "CharacterComponent")
			if type(cc) == "table" and type(cc.command_master) == "function" and not rawget(cc, "_hb_cp_kd") then
				local orig_cm = cc.command_master
				cc.command_master = function(self, unit, ctx, cmd, data, ...)
					if cmd == "do_knockdown" and unit and C.unit_alive(unit) then
						local aff = CP.get_unit_affixes(unit, C.current_game_state())
						if type(aff) == "table" and aff.knockdown_immune == true then
							return
						end
					end
					return orig_cm(self, unit, ctx, cmd, data, ...)
				end
				cc._hb_cp_kd = true
				cp_log("装上了：CharacterComponent.command_master (custom_perks kd)", "INFO")
			end

			local ss = rawget(_G, "StatusSettings")
			if type(ss) == "table" and type(ss.knockdown) == "table"
				and type(ss.knockdown.activate_master) == "function"
				and not rawget(ss.knockdown, "_hb_cp_kd") then
				local orig_kd = ss.knockdown.activate_master
				ss.knockdown.activate_master = function(unit, status_comp, inst, ...)
					if unit and C.unit_alive(unit) then
						local aff = CP.get_unit_affixes(unit, C.current_game_state())
						if type(aff) == "table" and aff.knockdown_immune == true then
							if type(inst) == "table" then inst.remove = true end
							return
						end
					end
					return orig_kd(unit, status_comp, inst, ...)
				end
				ss.knockdown._hb_cp_kd = true
				cp_log("装上了：StatusSettings.knockdown.activate_master (custom_perks kd)", "INFO")
			end

			-- 3.2 禁止鱼跃（CharacterStateMachine.change_state，仅作用于带 no_dive 词条的玩家）
			local csm = rawget(_G, "CharacterStateMachine")
			if type(csm) == "table" and type(csm.change_state) == "function" and not rawget(csm, "_hb_cp_nodive") then
				local orig_cs = csm.change_state
				csm.change_state = function(unit, ctx, next_state, ...)
					if is_in_state(next_state, "CharacterStateDodge") and C.is_player(unit) then
						local aff = CP.get_unit_affixes(unit, C.current_game_state())
						if type(aff) == "table" and aff.drawback_flag == "no_dive" then
							local st = type(ctx) == "table" and ctx.state or nil
							if type(st) == "table" and is_in_state(st.current_state, "CharacterStateTeleport") then
								local idle = rawget(_G, "CharacterStateIdle")
								if idle ~= nil then return orig_cs(unit, ctx, idle, ...) end
							end
							return
						end
					end
					return orig_cs(unit, ctx, next_state, ...)
				end
				csm._hb_cp_nodive = true
				cp_log("装上了：CharacterStateMachine.change_state (custom_perks no_dive)", "INFO")
			end

			-- 3.3 按人独立换弹耗时倍率（CharacterStateReload.update 缩放 dt，不污染共享武器表）
			local csr = rawget(_G, "CharacterStateReload")
			if type(csr) == "table" and type(csr.update) == "function" and not rawget(csr, "_hb_cp_rel") then
				local orig_ru = csr.update
				csr.update = function(unit, ctx, dt, ...)
					if type(dt) == "number" and dt > 0 and C.is_player(unit) then
						local aff = CP.get_unit_affixes(unit, C.current_game_state())
						if type(aff) == "table" and type(aff.reload_mult) == "number" and math.abs(aff.reload_mult - 1.0) > 1e-4 then
							local rm = clamp(aff.reload_mult, 0.4, 2.0)
							return orig_ru(unit, ctx, dt / rm, ...)
						end
					end
					return orig_ru(unit, ctx, dt, ...)
				end
				csr._hb_cp_rel = true
				cp_log("装上了：CharacterStateReload.update (custom_perks reload_mult)", "INFO")
			end

			-- 3.4 按人独立激光发热倍率（BeamweaponComponent.update_masters 按持枪人缩放热量增量）
			local bwc = rawget(_G, "BeamweaponComponent")
			if type(bwc) == "table" and type(bwc.update_masters) == "function" and not rawget(bwc, "_hb_cp_heat") then
				local orig_bu = bwc.update_masters
				bwc.update_masters = function(self, entities, dt, ...)
					local gs = BL.has_custom_perks_game() and C.current_game_state() or nil
					local pre = nil
					if gs and type(entities) == "table" then
						for wu, ctx in pairs(entities) do
							local st = type(ctx) == "table" and ctx.state or nil
							local owner = type(st) == "table" and st.owner_unit or nil
							if owner and type(st.heat) == "number" then
								local aff = CP.get_unit_affixes(owner, gs)
								if type(aff) == "table" and type(aff.laser_heat_mult) == "number" and math.abs(aff.laser_heat_mult - 1.0) > 1e-4 then
									pre = pre or {}
									pre[wu] = { st = st, heat = st.heat, mult = clamp(aff.laser_heat_mult, 0.3, 2.0) }
								end
							end
						end
					end
					local res = { orig_bu(self, entities, dt, ...) }
					if pre then
						for _, rec in pairs(pre) do
							local cur = tonumber(rec.st.heat)
							if cur and cur > rec.heat then
								local nh = clamp(rec.heat + (cur - rec.heat) * rec.mult, 0.0, 1.05)
								rec.st.heat = nh
								if rec.mult < 1.0 and nh < 1.0 and rec.st.overheated then
									rec.st.overheated = false
								end
							end
						end
					end
					return unpack(res, 1, table.maxn(res))
				end
				bwc._hb_cp_heat = true
				cp_log("装上了：BeamweaponComponent.update_masters (custom_perks laser_heat)", "INFO")
			end

			-- 3.5 按投掷者独立战备呼叫落地时间倍率（StratagemComponent.setup_master）
			local sc = rawget(_G, "StratagemComponent")
			if type(sc) == "table" and type(sc.setup_master) == "function" and not rawget(sc, "_hb_cp_callin") then
				local orig_sm = sc.setup_master
				sc.setup_master = function(self, unit, ctx, data, ...)
					local res = { orig_sm(self, unit, ctx, data, ...) }
					if BL.has_custom_perks_game() and type(ctx) == "table" and type(ctx.state) == "table" then
						local st = ctx.state
						local owner = st.owner_unit or (type(data) == "table" and data.owner_unit)
						if owner and C.unit_alive(owner) and type(st.stratagem_info) == "table" and type(st.stratagem_info.activation_time) == "number" then
							local aff = CP.get_unit_affixes(owner, C.current_game_state())
							if type(aff) == "table" and type(aff.strat_callin_mult) == "number" and math.abs(aff.strat_callin_mult - 1.0) > 1e-4 then
								local cur_t = tonumber(st.activation_time) or st.stratagem_info.activation_time
								local new_t = math.max(0.1, cur_t * clamp(aff.strat_callin_mult, 0.3, 2.0))
								st.extra_activation_time = new_t - st.stratagem_info.activation_time
								st.activation_time = new_t
							end
						end
					end
					return unpack(res, 1, table.maxn(res))
				end
				sc._hb_cp_callin = true
				cp_log("装上了：StratagemComponent.setup_master (custom_perks callin)", "INFO")
			end

			-- 3.6 命中吸血 / 击杀回血 / 按人穿甲与反重甲 / 按人元素弹头（走 HellBoxBus 单层 HealthComponent.command_master 总线）
			local hc = rawget(_G, "HealthComponent")
			if type(hc) == "table" and type(hc.command_master) == "function" and not rawget(hc, "_hb_cp_vamp") then
				CP._hc_vamp_pool = CP._hc_vamp_pool or {}
				CP._hc_vamp_depth = 0
				CP._hc_vamp_active = function()
					return BL.has_custom_perks_game() == true
				end
				CP._hc_vamp_pre = function(self, unit, ctx, cmd, data)
					if not unit or type(data) ~= "table" then return nil end
					local gs = C.current_game_state()
					if not gs then return nil end
					local owner, kind = resolve_attacker_owner(gs, data)
					if not owner or owner == unit or not C.unit_alive(owner) then return nil end
					local aaff = CP.get_unit_affixes(owner, gs)
					if type(aaff) ~= "table" then return nil end

					local replaced = false
					local want_elem = nil
					local track = false
					local pre_hp = nil
					local was_dead = false

					-- 排除燃烧/剧毒 DOT 跳伤，避免循环触发穿甲与元素附魔
					local is_dot = (data.armorignore == true and data.ignore_authoritative == true)
					if kind == "weapon" and not is_dot and CP.is_weapon_trigger_active(gs, owner, aaff) then
						if aaff.wep_ap_tier == "antitank" and not (data.ignore_armor == true and data.armorignore == true) then
							data = shallow_copy(data)
							data.armorpiercing = true
							data.ignore_armor = true
							data.armorignore = true
							replaced = true
						elseif aaff.wep_ap_tier == "ap" and data.armorpiercing ~= true then
							data = shallow_copy(data)
							data.armorpiercing = true
							replaced = true
						end
						if C.is_enemy(unit) and type(aaff.wep_elem) == "string" and ELEM_TPL[aaff.wep_elem] then
							local now_e = C.now_sec()
							if now_e >= (CP._elem_cd[unit] or 0) then
								want_elem = ELEM_TPL[aaff.wep_elem]
							end
						end
					end
					if C.is_enemy(unit) and type(ctx) == "table" and type(ctx.state) == "table"
						and ((tonumber(aaff.vamp_hit_pct) or 0) > 0 or (tonumber(aaff.kill_heal_pct) or 0) > 0) then
						track = true
						pre_hp = tonumber(ctx.state.hitpoints_real) or tonumber(ctx.state.hitpoints) or 0
						was_dead = ctx.state.is_dead == true or pre_hp <= (tonumber(ctx.state.constitution) or 0)
					end

					if want_elem or track then
						CP._hc_vamp_depth = CP._hc_vamp_depth + 1
						local d = CP._hc_vamp_depth
						local slot = CP._hc_vamp_pool[d]
						if not slot then
							slot = {}
							CP._hc_vamp_pool[d] = slot
						end
						slot.gs = gs
						slot.owner = owner
						slot.aaff = aaff
						slot.want_elem = want_elem
						slot.track = track
						slot.pre_hp = pre_hp
						slot.was_dead = was_dead
						if replaced then
							return "data", data, d
						end
						return nil, nil, d
					end
					if replaced then
						return "data", data
					end
					return nil
				end
				CP._hc_vamp_post = function(self, unit, ctx, cmd, data, a6, orig_hcm, d, ok)
					local slot = CP._hc_vamp_pool[d]
					local gs = slot and slot.gs or nil
					local owner = slot and slot.owner or nil
					local aaff = slot and slot.aaff or nil
					local want_elem = slot and slot.want_elem or nil
					local track = slot and slot.track or false
					local pre_hp = slot and slot.pre_hp or nil
					local was_dead = slot and slot.was_dead or false
					if slot then
						slot.gs = nil
						slot.owner = nil
						slot.aaff = nil
						slot.want_elem = nil
					end
					CP._hc_vamp_depth = d - 1
					if not ok then return end
					if want_elem and owner and C.unit_alive(unit) and not C.is_unit_dead(gs, unit) then
						if apply_status_safe(gs, unit, want_elem, owner) then
							CP._elem_cd[unit] = C.now_sec() + 0.35
						end
					end
					if track and owner and aaff and type(ctx) == "table" and type(ctx.state) == "table" then
						local now = C.now_sec()
						local post_hp = tonumber(ctx.state.hitpoints_real) or tonumber(ctx.state.hitpoints) or 0
						local lost = math.max(0, (pre_hp or 0) - post_hp)
						local now_dead = ctx.state.is_dead == true or post_hp <= (tonumber(ctx.state.constitution) or 0)
						local _, owner_max = C.get_hp_numbers(gs, owner)
						owner_max = math.max(1, tonumber(owner_max) or 100)
						-- 命中吸血（0.2s CD，单次上限 15% 最大生命防单发溢满）
						local vpct = tonumber(aaff.vamp_hit_pct) or 0
						if vpct > 0 and lost > 0 and now >= (CP._vamp_cd[owner] or 0) then
							local heal = math.min(owner_max * 0.15, lost * (clamp(vpct, 0, 25) / 100.0))
							if safe_heal_unit(gs, owner, heal) then
								CP._vamp_cd[owner] = now + 0.20
							end
						end
						-- 击杀回血（按最大生命百分比，0.25s CD，防 VIP 坑 #5）
						local kpct = tonumber(aaff.kill_heal_pct) or 0
						if kpct > 0 and (not was_dead) and now_dead and now >= (CP._kill_heal_cd[owner] or 0) then
							local heal = owner_max * (clamp(kpct, 0, 30) / 100.0)
							if safe_heal_unit(gs, owner, heal) then
								CP._kill_heal_cd[owner] = now + 0.25
							end
						end
					end
				end
				local bus = rawget(_G, "HellBoxBus")
				if type(bus) == "table" and type(bus.on_health_cmd) == "function" then
					bus.on_health_cmd("custom_perks_vamp", {
						order = 430,
						cmds = { do_damage = true },
						active = CP._hc_vamp_active,
						pre = CP._hc_vamp_pre,
						post = CP._hc_vamp_post,
						need_finally = true,
					}, hc)
				else
					local orig_hcm = hc.command_master
					hc.command_master = function(self, unit, ctx, cmd, data, a6)
						if cmd == "do_damage" and CP._hc_vamp_active() then
							local act, nd, tok = CP._hc_vamp_pre(self, unit, ctx, cmd, data)
							if act == "data" then data = nd end
							if tok ~= nil then
								local ok, r1, r2, r3 = pcall(orig_hcm, self, unit, ctx, cmd, data, a6)
								CP._hc_vamp_post(self, unit, ctx, cmd, data, a6, orig_hcm, tok, ok)
								if not ok then error(r1, 0) end
								return r1, r2, r3
							end
						end
						return orig_hcm(self, unit, ctx, cmd, data, a6)
					end
				end
				hc._hb_cp_vamp = true
				cp_log("装上了：HealthComponent.command_master (custom_perks vamp/kill_heal/ap/elem)", "INFO")
			end

			-- 3.7 客机侧穿甲/反重甲同步（HealthComponent.filter_slave_command）
			if type(hc) == "table" and type(hc.filter_slave_command) == "function" and not rawget(hc, "_hb_cp_fsc") then
				local orig_fsc = hc.filter_slave_command
				hc.filter_slave_command = function(self, unit, ctx, cmd, data, ...)
					if cmd == "do_damage" and BL.has_custom_perks_game() and type(data) == "table" then
						local is_dot = (data.armorignore == true and data.ignore_authoritative == true)
						if not is_dot then
							local gs = C.current_game_state()
							local owner, kind = resolve_attacker_owner(gs, data)
							if owner and owner ~= unit and kind == "weapon" and C.unit_alive(owner) then
								local aaff = CP.get_unit_affixes(owner, gs)
								if type(aaff) == "table" and CP.is_weapon_trigger_active(gs, owner, aaff) then
									if aaff.wep_ap_tier == "antitank" and not (data.ignore_armor == true and data.armorignore == true) then
										data = shallow_copy(data)
										data.armorpiercing = true
										data.ignore_armor = true
										data.armorignore = true
									elseif aaff.wep_ap_tier == "ap" and data.armorpiercing ~= true then
										data = shallow_copy(data)
										data.armorpiercing = true
									end
								end
							end
						end
					end
					return orig_fsc(self, unit, ctx, cmd, data, ...)
				end
				hc._hb_cp_fsc = true
				cp_log("装上了：HealthComponent.filter_slave_command (custom_perks ap)", "INFO")
			end

			-- 3.8 按持枪人独立射速 / 散布 / 弹匣容量 / 实弹穿透（FirearmComponent + LauncherComponent，不污染共享表）
			local function weapon_short_key(wu)
				if not wu or not C.unit_alive(wu) then return "" end
				local U = rawget(_G, "Unit")
				if type(U) == "table" and type(U.get_data) == "function" then
					local ok, sp = pcall(U.get_data, wu, "settings_path")
					if ok and type(sp) == "string" then
						return sp:match("([^/]+)$") or sp
					end
				end
				return ""
			end

			local function collect_weapon_overrides(gs, entities, is_master, is_firearm)
				local items = {}
				if not BL.has_custom_perks_game() or type(entities) ~= "table" then
					return items
				end
				for wu, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" then
						local wielder = (type(C.weapon_wielder) == "function" and C.weapon_wielder(wu)) or st.owner_unit
						local aff = (wielder and C.is_player(wielder)) and CP.get_unit_affixes(wielder, gs) or nil
						local trig = (type(aff) == "table") and CP.is_weapon_trigger_active(gs, wielder, aff) or false

						-- A) 个人弹匣容量倍率（仅主端实例状态，跳过无弹匣一次性武器，条件失效自动还原）
						if is_master and type(st.magazine_capacity) == "number" and st.magazine_capacity >= 1 then
							local wk = weapon_short_key(wu)
							local want_mag = (trig and not NO_MAG_WEPS[wk] and type(aff.wep_mag_mult) == "number")
								and clamp(aff.wep_mag_mult, 0.5, 3.0) or 1.0
							if math.abs(want_mag - 1.0) > 1e-4 then
								if st._hb_cp_mag_orig == nil then
									st._hb_cp_mag_orig = st.magazine_capacity
								end
								local want_cap = clamp(math.floor(st._hb_cp_mag_orig * want_mag + 0.5), 1, 255)
								if st.magazine_capacity ~= want_cap then
									local was_full = (tonumber(st.rounds) or 0) >= st.magazine_capacity
									st.magazine_capacity = want_cap
									if was_full and want_cap > (tonumber(st.rounds) or 0) then
										st.rounds = want_cap
									elseif (tonumber(st.rounds) or 0) > want_cap then
										st.rounds = want_cap
									end
								end
							elseif st._hb_cp_mag_orig ~= nil then
								local orig_cap = st._hb_cp_mag_orig
								st.magazine_capacity = orig_cap
								if (tonumber(st.rounds) or 0) > orig_cap then
									st.rounds = orig_cap
								end
								st._hb_cp_mag_orig = nil
							end
						end

						if trig then
							local ov = nil
							-- B) 个人射速倍率（主从双端单帧临时缩放 round_delay，结束即还原）
							if type(aff.wep_rof_mult) == "number" and math.abs(aff.wep_rof_mult - 1.0) > 1e-4 then
								local rf = clamp(aff.wep_rof_mult, 0.5, 2.5)
								if type(st.round_delay) == "number" and st.round_delay > 0 then
									ov = ov or {}
									ov.round_delay = st.round_delay / rf
								end
								if (not is_firearm) and type(st.burst_round_delay) == "number" and st.burst_round_delay > 0 then
									ov = ov or {}
									ov.burst_round_delay = st.burst_round_delay / rf
								end
							end
							-- C) 个人精准/散布倍率（主从双端单帧临时缩放 spread）
							if type(aff.wep_spread_mult) == "number" and math.abs(aff.wep_spread_mult - 1.0) > 1e-4 then
								local sm = clamp(aff.wep_spread_mult, 0.2, 2.0)
								if type(st.spread) == "number" then
									ov = ov or {}
									ov.spread = clamp(st.spread * sm, 0, 85)
								end
								if type(st.spread_min) == "number" then
									ov = ov or {}
									ov.spread_min = clamp(st.spread_min * sm, 0, 85)
								end
								if type(st.spread_max) == "number" then
									ov = ov or {}
									ov.spread_max = clamp(st.spread_max * sm, 0, 85)
								end
							end
							if ov and next(ov) ~= nil then
								items[#items + 1] = { tbl = st, overrides = ov }
							end
							-- D) 实弹穿透（仅 FirearmComponent 主端且正在开火瞬间覆写，绝不触碰激光武器）
							if is_master and is_firearm and (aff.wep_pierce == "piercing" or aff.wep_pierce == "unstoppable")
								and (st.firing_auto == true or st.firing_single == true) then
								local wi = type(ctx.settings) == "table" and ctx.settings.weapon_info or nil
								local attrs = type(wi) == "table" and wi.attributes or nil
								if type(attrs) == "table" then
									if aff.wep_pierce == "unstoppable" then
										items[#items + 1] = { tbl = attrs, overrides = { unstoppable = true } }
									else
										items[#items + 1] = { tbl = attrs, overrides = { piercing = true } }
									end
								end
							end
						end
					end
				end
				return items
			end

			local fc = rawget(_G, "FirearmComponent")
			if type(fc) == "table" and type(fc.update_masters) == "function" and not rawget(fc, "_hb_cp_fc_um") then
				local orig_fc_um = fc.update_masters
				fc.update_masters = function(self, entities, dt, ...)
					local gs = C.current_game_state()
					local items = collect_weapon_overrides(gs, entities, true, true)
					return with_temp_overrides(items, orig_fc_um, self, entities, dt, ...)
				end
				fc._hb_cp_fc_um = true
				cp_log("装上了：FirearmComponent.update_masters (custom_perks weapon_mods)", "INFO")
			end
			if type(fc) == "table" and type(fc.update_slaves) == "function" and not rawget(fc, "_hb_cp_fc_us") then
				local orig_fc_us = fc.update_slaves
				fc.update_slaves = function(self, entities, dt, ...)
					local gs = C.current_game_state()
					local items = collect_weapon_overrides(gs, entities, false, true)
					return with_temp_overrides(items, orig_fc_us, self, entities, dt, ...)
				end
				fc._hb_cp_fc_us = true
				cp_log("装上了：FirearmComponent.update_slaves (custom_perks weapon_mods)", "INFO")
			end

			local lc = rawget(_G, "LauncherComponent")
			if type(lc) == "table" and type(lc.update_masters) == "function" and not rawget(lc, "_hb_cp_lc_um") then
				local orig_lc_um = lc.update_masters
				lc.update_masters = function(self, entities, dt, ...)
					local gs = C.current_game_state()
					local items = collect_weapon_overrides(gs, entities, true, false)
					return with_temp_overrides(items, orig_lc_um, self, entities, dt, ...)
				end
				lc._hb_cp_lc_um = true
				cp_log("装上了：LauncherComponent.update_masters (custom_perks weapon_mods)", "INFO")
			end
		end

		-- ============================================================ 4. 冲刺体力 / 鱼跃换弹散热（接入 C.add_cc_post）
		if type(C.add_cc_post) == "function" then
			C.add_cc_post("hb_custom_perks_cc", function(cc_self, entities, dt, state)
				if not BL.has_custom_perks_game() then return end
				for u, ctx in pairs(entities) do
					local st = type(ctx) == "table" and ctx.state or nil
					if type(st) == "table" and C.is_player(u) then
						local aff = CP.get_unit_affixes(u, state)
						if type(aff) == "table" then
							-- 冲刺体力消耗倍率（0.0 = 无限体力）
							if type(aff.stamina_drain) == "number" and math.abs(aff.stamina_drain - 1.0) > 1e-4 then
								local sd = clamp(aff.stamina_drain, 0.0, 2.5)
								local ci = type(ctx.settings) == "table" and ctx.settings.character_info or nil
								local max_s = (type(ci) == "table" and tonumber(ci.sprint_stamina)) or 5.0
								local cur_s = tonumber(st.sprint_stamina)
								if cur_s ~= nil then
									if sd <= 1e-4 then
										st.sprint_stamina = max_s
									else
										local prev = CP._prev_stam[u]
										local in_sprint = is_in_state(st.current_substate, "CharacterSubstateSprint")
										if in_sprint and type(prev) == "number" and cur_s < prev then
											local lost = prev - cur_s
											st.sprint_stamina = clamp(prev - lost * sd, 0, max_s)
										end
									end
									CP._prev_stam[u] = st.sprint_stamina
								end
							end
							-- 鱼跃自动换弹散热（边沿触发）
							if aff.dive_reload == true then
								local in_dodge = is_in_state(st.current_state, "CharacterStateDodge")
								if in_dodge and not CP._dive_seq[u] then
									CP._dive_seq[u] = true
									local cw = st.current_weapon
									if cw and C.unit_alive(cw) then
										local ea = rawget(_G, "EntityAux")
										if type(ea) == "table" and type(ea.state_master) == "function" then
											local ok_f, has_f = pcall(ea.has_component_master, cw, "firearm")
											if ok_f and has_f then
												local ok_s, ws = pcall(ea.state_master, cw, "firearm")
												if ok_s and type(ws) == "table" and type(ws.magazine_capacity) == "number" then
													ws.ammo = ws.magazine_capacity
													ws.dirty = true
												end
											end
											local ok_b, has_b = pcall(ea.has_component_master, cw, "beamweapon")
											if ok_b and has_b then
												local ok_s, ws = pcall(ea.state_master, cw, "beamweapon")
												if ok_s and type(ws) == "table" then
													ws.heat = 0
													ws.overheated = false
												end
											end
										end
									end
								elseif not in_dodge then
									CP._dive_seq[u] = false
								end
							end
						end
					end
				end
			end)
		end

		-- ============================================================ 5. 主循环（护甲 / 脱战回血 / 倒地流血 / 战备冷却倍率 / 静默隐身）
		local function step_custom_perks(state, dt)
			local step_dt = (type(dt) == "number" and dt > 0) and dt or 0
			CP._hook_acc = (CP._hook_acc or 1.0) + step_dt
			if CP._hook_acc >= 1.0 then
				CP._hook_acc = 0
				ensure_hooks()
			end
			if type(state) ~= "table" then return end
			local active = BL.has_custom_perks_game()
			if not active then
				if not CP._was_active then return end
				CP._was_active = false
			else
				CP._was_active = true
			end
			local ea = rawget(_G, "EntityAux")
			local now = C.now_sec()

			for _, u in ipairs(C.all_alive_avatars(state)) do
				if C.is_player(u) then
					local aff = active and CP.get_unit_affixes(u, state) or nil
					local m_hs = C.health_master_state(state, u)
					local s_hs = C.health_slave_state(state, u)

					-- 5.1 个人护甲等级覆写（仅当全局 K01 为 vanilla 时应用，避免与 K01 冲突）
					if tostring(C.p("k01_armor", "vanilla")) == "vanilla" and type(C._sync_armor_state) == "function" then
						local tier = type(aff) == "table" and aff.armor_tier or "vanilla"
						local preset = (tier ~= "vanilla" and type(C.ARMOR_PRESETS) == "table") and C.ARMOR_PRESETS[tier] or nil
						if type(m_hs) == "table" and (preset ~= nil or m_hs._hb_ctl_armor_orig ~= nil) then
							C._sync_armor_state(u, m_hs, true, preset)
						end
						if type(s_hs) == "table" and s_hs ~= m_hs and (preset ~= nil or s_hs._hb_ctl_armor_orig ~= nil) then
							C._sync_armor_state(u, s_hs, false, preset)
						end
					end

					-- 5.2 脱战每秒回血 / 禁用原版自动回血（仅当 K02 为 vanilla 时接管）
					if type(m_hs) == "table" and tostring(C.p("k02_regen_mode", "vanilla")) == "vanilla"
						and type(ea) == "table" and type(ea.queue_command_master) == "function" then
						local no_regen = type(aff) == "table" and aff.drawback_flag == "no_regen"
						local rpct = type(aff) == "table" and (tonumber(aff.regen_pct) or 0) or 0
						local downed_or_dead = C.is_unit_downed(state, u) or C.is_unit_dead(state, u)
						if not no_regen and rpct <= 0 then
							if m_hs._hb_cp_decay_orig ~= nil and not downed_or_dead then
								pcall(ea.queue_command_master, u, "health", "set_health_decay", m_hs._hb_cp_decay_orig)
								m_hs._hb_cp_decay_orig = nil
								m_hs._hb_cp_decay_set = nil
							end
						elseif not downed_or_dead then
							local cur = tonumber(m_hs.hitpoints_decay) or 0
							if m_hs._hb_cp_decay_set == nil then
								m_hs._hb_cp_decay_orig = cur
							end
							local want = 0
							if not no_regen and rpct > 0 then
								local cs = C.comp_master_state(state, "character", u)
								if cs and type(C.is_player_still) == "function" and C.is_player_still(state, u, cs) then
									local max_hp = math.max(1, tonumber(m_hs.max_hitpoints) or 100)
									want = -(clamp(rpct, 0, 15) / 100.0) * max_hp
								else
									want = m_hs._hb_cp_decay_orig or cur
								end
							end
							if math.abs(cur - want) > 1e-4 then
								pcall(ea.queue_command_master, u, "health", "set_health_decay", want)
								m_hs._hb_cp_decay_set = want
							end
						end
					end

					-- 5.3 倒地流血速度倍率 & 倒地即阵亡（glass_down）
					if type(m_hs) == "table" and C.is_unit_downed(state, u) and not C.is_unit_dead(state, u) and type(aff) == "table" then
						if aff.drawback_flag == "glass_down" then
							if not m_hs._hb_cp_glass_sent then
								m_hs._hb_cp_glass_sent = true
								local cons = tonumber(m_hs.constitution) or -100
								local last_own = (m_hs.last_damage_owner_unit and C.unit_alive(m_hs.last_damage_owner_unit)) and m_hs.last_damage_owner_unit or nil
								local last_atk = (m_hs.last_damage_attacker_unit and C.unit_alive(m_hs.last_damage_attacker_unit)) and m_hs.last_damage_attacker_unit or nil
								-- 优先走原版 HealthComponent.command_master("set_hitpoints")，完整触发 update_stats 与 on_killed 事件
								local queued = false
								if type(ea) == "table" and type(ea.queue_command_master) == "function" then
									local ok_q = pcall(ea.queue_command_master, u, "health", "set_hitpoints", {
										new_hitpoints = cons - 1,
										owner_unit = last_own,
										attacker_unit = last_atk,
									})
									queued = (ok_q == true)
								end
								if not queued then
									local em = state.entity_manager
									local hcomp = type(em) == "table" and type(em.components) == "table" and em.components.health or nil
									if type(hcomp) == "table" and type(hcomp.set_protected) == "function" then
										pcall(hcomp.set_protected, hcomp, m_hs, "hitpoints_real", cons - 1)
									else
										m_hs.hitpoints_real = cons - 1
									end
									m_hs.hitpoints = math.floor(cons - 1)
									m_hs.dirty = true
								end
							end
						elseif type(aff.bleedout_mult) == "number" and math.abs(aff.bleedout_mult - 1.0) > 1e-4 then
							local bm = clamp(aff.bleedout_mult, 0.25, 3.0)
							if m_hs._hb_cp_bleed_orig == nil then
								m_hs._hb_cp_bleed_orig = tonumber(m_hs.constitution_decay) or 10
							end
							m_hs.constitution_decay = math.max(0.5, m_hs._hb_cp_bleed_orig * bm)
						end
					elseif type(m_hs) == "table" then
						m_hs._hb_cp_glass_sent = nil
						if m_hs._hb_cp_bleed_orig ~= nil then
							m_hs.constitution_decay = m_hs._hb_cp_bleed_orig
							m_hs._hb_cp_bleed_orig = nil
						end
					end

					-- 5.4 按人独立战备冷却倍率（InventoryComponent.stratagem_cooldown_multiplier）
					local inv = C.comp_master_state(state, "inventory", u)
					if type(inv) == "table" then
						local want_cd = (type(aff) == "table" and type(aff.strat_cd_mult) == "number")
							and clamp(aff.strat_cd_mult, 0.3, 2.5) or 1.0
						if math.abs(want_cd - 1.0) > 1e-4 then
							if inv._hb_cp_cd_orig == nil then
								inv._hb_cp_cd_orig = tonumber(inv.stratagem_cooldown_multiplier) or 1.0
							end
							local target = inv._hb_cp_cd_orig * want_cd
							if math.abs((tonumber(inv.stratagem_cooldown_multiplier) or 1.0) - target) > 1e-4 then
								inv.stratagem_cooldown_multiplier = target
							end
						elseif inv._hb_cp_cd_orig ~= nil then
							inv.stratagem_cooldown_multiplier = inv._hb_cp_cd_orig
							inv._hb_cp_cd_orig = nil
						end
					end

					-- 5.5 脱战隐身（静默协议参数化状态机：脱战 8s 置 invisibility_level，开火/移动近敌破隐）
					if type(aff) == "table" and aff.stealth_cloak == true then
						local cs = C.comp_master_state(state, "character", u)
						local rec = CP._cloak[u]
						if not rec then
							rec = { combat_at = now, cloaked = false }
							CP._cloak[u] = rec
						end
						local sname = type(cs) == "table" and C.state_name(cs.current_state) or nil
						if sname == "CharacterStateFire" or sname == "CharacterStateAimFire"
							or sname == "CharacterStateWalkFire" or sname == "CharacterStateAimWalkFire"
							or sname == "CharacterStateStratagemsThrow" or sname == "CharacterStateThrow"
							or sname == "CharacterStateSeated" then
							if rec.cloaked then
								CP._cloak_boost[u] = now + 1.5
							end
							rec.cloaked = false
							rec.combat_at = now
						elseif not rec.cloaked and (now - rec.combat_at) >= 8.0 and not C.is_unit_downed(state, u) then
							rec.cloaked = true
						end
						if type(cs) == "table" then
							if rec.cloaked then
								cs.invisibility_level = math.max(tonumber(cs.invisibility_level) or 0, 1)
								cs._hb_cp_cloaked = true
							elseif cs._hb_cp_cloaked then
								cs.invisibility_level = 0
								cs._hb_cp_cloaked = nil
							end
						end
					else
						local cs = C.comp_master_state(state, "character", u)
						if type(cs) == "table" and cs._hb_cp_cloaked then
							cs.invisibility_level = 0
							cs._hb_cp_cloaked = nil
						end
						CP._cloak[u] = nil
					end
				end
			end
		end

		bus.on_tick("hb_custom_perks", function(state, dt)
			local ok, err = pcall(step_custom_perks, state, dt)
			if not ok then log_once_err("tick", err) end
		end)

		bus.on_reset("hb_custom_perks", function()
			CP._vamp_cd = {}
			CP._kill_heal_cd = {}
			CP._elem_cd = {}
			CP._trig_cache = {}
			CP._dive_seq = {}
			CP._prev_stam = {}
			CP._cloak = {}
			CP._cloak_boost = {}
			CP._spawn_done = {}
		end)

		-- ============================================================ 6. 平台武器改造（接入 C.add_weapon_layer_contrib）
		function CP.parse_weapon_mods(raw)
			local out = {}
			if type(raw) ~= "string" or raw == "" then return out end
			for row in raw:gmatch("[^|]+") do
				local wk, rest = row:match("^([%w_]+)~(.+)$")
				if wk and rest and C.WEAPON_KIND and C.WEAPON_KIND[wk] then
					local mods = {}
					local n = 0
					for kv in rest:gmatch("[^,]+") do
						local mk, mv = kv:match("^([%w_]+):(.+)$")
						if mk and mv then
							if mk == "ap" then
								mods[mk] = (mv == "1" or mv == "true")
							elseif mk == "pierce" or mk == "elem" then
								mods[mk] = mv
							else
								local num = tonumber(mv)
								if num then mods[mk] = num end
							end
							n = n + 1
						end
					end
					if n > 0 then
						out[wk] = mods
					end
				end
			end
			return out
		end

		local function current_weapon_mods()
			local raw = tostring(C.p("hb_cweps", ""))
			if raw ~= CP._wep_cache_raw then
				CP._wep_cache_raw = raw
				CP._wep_cache_tbl = CP.parse_weapon_mods(raw)
			end
			return CP._wep_cache_tbl, raw
		end

		local function merge_mult(e, path, m, lo, hi)
			local cur = e[path]
			if type(cur) == "table" and type(cur.mult) == "number" then
				local new_lo = cur.min
				if lo ~= nil and (new_lo == nil or lo > new_lo) then new_lo = lo end
				local new_hi = cur.max
				if hi ~= nil and (new_hi == nil or hi < new_hi) then new_hi = hi end
				e[path] = { mult = cur.mult * m, min = new_lo, max = new_hi }
			else
				e[path] = { mult = m, min = lo, max = hi }
			end
		end

		if type(C.add_weapon_layer_contrib) == "function" then
			C.add_weapon_layer_contrib("hb_custom_weapons", function(layer)
				local wmods, raw = current_weapon_mods()
				if raw == "" or next(wmods) == nil then return nil end

				for wk, mods in pairs(wmods) do
					local kind = C.WEAPON_KIND and C.WEAPON_KIND[wk]
					if kind then
						local e = C.ensure_layer_entry(layer, wk)
						local projs = LINKED_PROJS[wk]

						-- 0) dmg：伤害倍率（含主武器/激光/电弧/喷火/爆炸/修理工具与关联抛射物）
						if type(mods.dmg) == "number" and math.abs(mods.dmg - 1.0) > 1e-4 then
							local dm = clamp(mods.dmg, 0.2, 5.0)
							if kind == "firearm" or kind == "assisted" then
								merge_mult(e, "weapon_info.power", dm, 1, nil)
								merge_mult(e, "weapon_info.power_crit", dm, 1, nil)
							elseif kind == "beam" or kind == "flame" then
								merge_mult(e, "weapon_info.damage_per_second", dm, 1, nil)
								merge_mult(e, "weapon_info.power", dm, 1, nil)
							elseif kind == "arc" then
								merge_mult(e, "weapon_info.damage_min", dm, 1, nil)
								merge_mult(e, "weapon_info.damage_max", dm, 1, nil)
							elseif kind == "repair" then
								merge_mult(e, "weapon_info.heal_per_second", dm, 1, nil)
							end
							if C.NATIVE_EXPLOSIVE_WEAPONS and C.NATIVE_EXPLOSIVE_WEAPONS[wk] then
								merge_mult(e, "explosive_info.blast_power", dm, 1, nil)
								merge_mult(e, "explosive_info.center_power", dm, 1, nil)
							end
							if projs then
								for _, pk in ipairs(projs) do
									local pe = C.ensure_layer_entry(layer, pk)
									merge_mult(pe, "explosive_info.blast_power", dm, 1, nil)
									merge_mult(pe, "explosive_info.center_power", dm, 1, nil)
								end
							end
						end

						-- 1) rof：射速倍率（电弧缩放蓄力时间倒数）
						if type(mods.rof) == "number" and math.abs(mods.rof - 1.0) > 1e-4 then
							local rf = clamp(mods.rof, 0.3, 4.0)
							if kind == "firearm" or kind == "launcher" then
								merge_mult(e, "weapon_info.firerate", rf, 1, nil)
							elseif kind == "arc" then
								merge_mult(e, "weapon_info.max_charge_time", 1.0 / rf, 0.05, nil)
							end
						end

						-- 2) mag：弹匣容量倍率（跳过激光/电弧/一次性武器）
						if type(mods.mag) == "number" and math.abs(mods.mag - 1.0) > 1e-4
							and not NO_MAG_WEPS[wk] and (kind == "firearm" or kind == "launcher" or kind == "flame") then
							local mm = clamp(mods.mag, 0.25, 4.0)
							merge_mult(e, "weapon_info.magazine_capacity", mm, 1, nil)
						end

						-- 3) res：备用弹匣倍率（严守 uint4=15 / uint8=99 网络硬上限）
						if type(mods.res) == "number" and math.abs(mods.res - 1.0) > 1e-4 and not NO_RESERVE_WEPS[wk] then
							local rm = clamp(mods.res, 0.25, 4.0)
							local cap = (kind == "launcher" or (C.K10_PICKUP_MAG_CAP_15 and C.K10_PICKUP_MAG_CAP_15[wk])) and 15 or 99
							merge_mult(e, "weapon_info.magazines", rm, 1, cap)
							merge_mult(e, "weapon_info.magazines_max", rm, 1, cap)
						end

						-- 4) reload：换弹耗时倍率
						if type(mods.reload) == "number" and math.abs(mods.reload - 1.0) > 1e-4 then
							local rl = clamp(mods.reload, 0.25, 3.0)
							merge_mult(e, "weapon_info.reload_time", rl, 0.1, nil)
							merge_mult(e, "weapon_info.reload_time_empty", rl, 0.1, nil)
							merge_mult(e, "weapon_info.overheat_reload_time", rl, 0.1, nil)
						end

						-- 5) spread：散布倍率（三叉戟弧度上限 1.48，其余 85°）
						if type(mods.spread) == "number" and math.abs(mods.spread - 1.0) > 1e-4 then
							local sp = clamp(mods.spread, 0.0, 4.0)
							if wk == "wep_lasershotgun_01" then
								merge_mult(e, "weapon_info.spread", sp, 0, 1.48)
							elseif kind == "firearm" or kind == "launcher" or kind == "assisted" then
								merge_mult(e, "weapon_info.spread", sp, 0, 85)
								merge_mult(e, "weapon_info.spread_min", sp, 0, 85)
								merge_mult(e, "weapon_info.spread_max", sp, 0, 85)
							end
						end

						-- 6) range：射程倍率
						if type(mods.range) == "number" and math.abs(mods.range - 1.0) > 1e-4 then
							local rg = clamp(mods.range, 0.4, 3.0)
							merge_mult(e, "weapon_info.range", rg, 1, nil)
							merge_mult(e, "weapon_info.max_range", rg, 0.5, nil)
						end

						-- 7) heat：激光发热倍率（仅 beam）
						if type(mods.heat) == "number" and math.abs(mods.heat - 1.0) > 1e-4 and kind == "beam" then
							local ht = clamp(mods.heat, 0.2, 3.0)
							merge_mult(e, "weapon_info.heat_per_second", ht, 0.01, nil)
							merge_mult(e, "weapon_info.heat_per_shot", ht, 0.01, nil)
						end

						-- 8) blast：爆炸范围倍率（仅原生爆炸武器及关联抛射物）
						if type(mods.blast) == "number" and math.abs(mods.blast - 1.0) > 1e-4 then
							local bl = clamp(mods.blast, 0.4, 2.5)
							if C.NATIVE_EXPLOSIVE_WEAPONS and C.NATIVE_EXPLOSIVE_WEAPONS[wk] then
								merge_mult(e, "explosive_info.blast_radius", bl, 0.1, nil)
								merge_mult(e, "explosive_info.center_radius", bl, 0.05, nil)
							end
							if projs then
								for _, pk in ipairs(projs) do
									local pe = C.ensure_layer_entry(layer, pk)
									merge_mult(pe, "explosive_info.blast_radius", bl, 0.1, nil)
									merge_mult(pe, "explosive_info.center_radius", bl, 0.05, nil)
								end
							end
						end

						-- 9) ap：赋予穿甲
						if mods.ap == true then
							if kind == "firearm" or kind == "beam" or kind == "arc" or kind == "flame" or kind == "assisted" then
								e["weapon_info.attributes.armorpiercing"] = { set = true }
							end
							if C.NATIVE_EXPLOSIVE_WEAPONS and C.NATIVE_EXPLOSIVE_WEAPONS[wk] then
								e["explosive_info.armorpiercing"] = { set = true }
							end
							if projs then
								for _, pk in ipairs(projs) do
									local pe = C.ensure_layer_entry(layer, pk)
									pe["explosive_info.armorpiercing"] = { set = true }
								end
							end
						end

						-- 10) pierce：穿透模式（仅 firearm，严禁给 beam 加 unstoppable 防 weapon_utility.lua:562 崩溃）
						if kind == "firearm" and (mods.pierce == "piercing" or mods.pierce == "unstoppable") then
							if mods.pierce == "piercing" then
								e["weapon_info.attributes.piercing"] = { set = true }
							else
								e["weapon_info.attributes.unstoppable"] = { set = true }
							end
						end

						-- 11) elem：元素附魔（复用已核实的 C.ELEMENT_TEMPLATES）
						if type(mods.elem) == "string" and C.ELEMENT_TEMPLATES and C.ELEMENT_TEMPLATES[mods.elem]
							and (kind == "firearm" or kind == "beam" or kind == "arc" or kind == "flame") then
							e["weapon_info.hit_status_effects"] = { append_unique = C.ELEMENT_TEMPLATES[mods.elem] }
						end
					end
				end

				return "cw:" .. raw
			end)
		end

		ensure_hooks()
	end
end
