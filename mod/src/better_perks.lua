-- [better perks] 「更好的战略配备」6 项天赋机制（4 原版增强 + 2 全新天赋）。
-- 由 build.py 追加到 character_state_machine 末尾，位于 better_loadout_menu.lua 之后、better_gear.lua 之前。
--
-- 包含：
--   1. perk_lasersight        激光瞄准模块：保留激光线 + 激光瞄准单位绿色战备优先攻击 + 仅对直射武器生效（战备武器暴击伤害+75%，主/副武器暴击伤害+25%，射程+50%）
--   2. perk_heavy_armor       重型护甲：保留重甲护甲 + 移除移速惩罚 + 免疫击倒 + 受到伤害减免50%
--   3. perk_strong_arm        有力的臂膀：保留远投 + 近战伤害+50 + 受击判定增至2个目标（最多一次打两个）
--   4. perk_precision_call_in 精准呼叫：呼叫时间降低50% + 有冷却的蓝色战备选1个局内给2个且各自独立计算冷却
--   5. perk_reload_master     装填大师（新）：出生与自己呼叫的战备武器落地直接满备弹；背负补给包时可为载具/机甲的机枪、机炮与重步者喷火器按换弹装满（不含重步者大炮）
--   6. perk_driver_license    机动车驾驶证（新）：驾驶载具/机甲时，启动与停止加速度+100%，所有载具移动速度+50%
do
	local BP = BetterPerks or {}

	BetterPerks = BP

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "better_perks", tostring(msg))
		end
	end

	local function active()
		local bl = rawget(_G, "BetterLoadout")

		return type(bl) == "table" and type(bl.is_active_game) == "function" and bl.is_active_game() == true
	end

	local function game_state()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if not sm or sm:get_current_state_name() ~= "game" then
			return nil
		end

		return sm:get_current_state()
	end

	local function get_perk(unit, state)
		local bl = rawget(_G, "BetterLoadout")

		if type(bl) == "table" and type(bl.get_unit_perk) == "function" then
			return bl.get_unit_perk(unit, state)
		end

		return nil
	end

	local function master_ctx(state, comp_name, unit)
		local em = type(state) == "table" and state.entity_manager
		local groups = type(em) == "table" and em.component_name_to_contexts
		local grp = type(groups) == "table" and groups[comp_name]

		return type(grp) == "table" and type(grp.master) == "table" and grp.master[unit] or nil
	end

	local function slave_ctx(state, comp_name, unit)
		local em = type(state) == "table" and state.entity_manager
		local groups = type(em) == "table" and em.component_name_to_contexts
		local grp = type(groups) == "table" and groups[comp_name]

		return type(grp) == "table" and type(grp.slave) == "table" and grp.slave[unit] or nil
	end

	local function shallow_copy(t)
		local out = {}

		for k, v in pairs(t) do
			out[k] = v
		end

		return out
	end

	local function unit_path_of(unit)
		if not unit then
			return ""
		end

		local ok1, sp = pcall(Unit.get_data, unit, "settings_path")

		if ok1 and type(sp) == "string" and sp ~= "" then
			return sp
		end

		local ok2, s = pcall(function()
			return LuaSettingsManager:get_settings_by_unit(unit)
		end)

		if ok2 and type(s) == "table" then
			local p = s.unit_path or s.settings_path or s.name

			if type(p) == "string" and p ~= "" then
				return p
			end
		end

		return ""
	end

	-- ----------------------------------------------------------------------
	-- 1. 武器实例级参数修正（激光瞄准模块：仅直射武器，战备武器暴击+75%、主/副武器暴击+25%、射程+50%；装填大师：落地满备弹）
	-- ----------------------------------------------------------------------
	local patched_weapons = setmetatable({}, { __mode = "k" }) -- unit -> { base_settings, base_wi, perk_key, rm_full_done }

	local function get_weapon_comp(state, wunit)
		for _, cname in ipairs({ "firearm", "beamweapon", "flameweapon", "arcweapon" }) do
			local ctx = master_ctx(state, cname, wunit)

			if ctx then
				return cname, ctx
			end
		end

		return nil, nil
	end

	-- 直射武器判定：仅 firearm（实弹/直瞄火箭/等离子）与 beamweapon（激光束）属于直射；
	-- 明确排除抛物线（launcher/throwable_weapon：雷鸣、榴弹、突击队、爆破包）、喷射（flameweapon：焚化炉、毒气枪、烈焰手枪）与电弧（arcweapon）
	local function is_direct_fire_comp(cname)
		return cname == "firearm" or cname == "beamweapon"
	end

	local function fill_weapon_full_ammo(state, wunit)
		if not wunit or not Unit.alive(wunit) or not EntityAux.owned(wunit) then
			return
		end

		local cname, ctx = get_weapon_comp(state, wunit)

		if not ctx or type(ctx.state) ~= "table" or cname == "arcweapon" then
			return
		end

		local st = ctx.state
		local wi = st.weapon_info or (ctx.settings and ctx.settings.weapon_info)

		if type(wi) ~= "table" then
			local ok, s = pcall(function()
				return LuaSettingsManager:get_settings_by_unit(wunit)
			end)

			wi = ok and type(s) == "table" and s.weapon_info or nil
		end

		local max_mags = (type(st.magazines_max) == "number" and st.magazines_max > 0 and st.magazines_max)
			or (type(wi) == "table" and type(wi.magazines_max) == "number" and wi.magazines_max > 0 and wi.magazines_max)
			or nil
		local cap = (type(wi) == "table" and type(wi.magazine_capacity) == "number" and wi.magazine_capacity > 0 and wi.magazine_capacity)
			or (type(st.magazine_capacity) == "number" and st.magazine_capacity > 0 and st.magazine_capacity)
			or nil

		-- 注意：firearm / flameweapon 的 rounds 与 num_mags 为受保护字段，必须通过 set_ammo 命令写入；
		-- beamweapon 的 set_ammo 会把 num_rounds 当成 heat(0..1) 写入，绝不可传 num_rounds！
		if cname == "beamweapon" then
			if max_mags then
				pcall(EntityAux.queue_command_master, wunit, "beamweapon", "set_ammo", {
					num_mags = max_mags,
				})
			end
		elseif max_mags or cap then
			pcall(EntityAux.queue_command_master, wunit, cname, "set_ammo", {
				num_mags = max_mags,
				num_rounds = cap,
				infinite_mags = st.infinite_mags,
			})
		end
	end

	local function apply_weapon_perk_mods(state, wunit, perk_name, do_rm_full, is_support)
		if not wunit or not Unit.alive(wunit) then
			return
		end

		local cname, ctx = get_weapon_comp(state, wunit)

		if not ctx or type(ctx.state) ~= "table" then
			return
		end

		local sctx = slave_ctx(state, cname, wunit)
		local cur_wi = (sctx and type(sctx.state) == "table" and type(sctx.state.weapon_info) == "table" and sctx.state.weapon_info)
			or (type(ctx.state.weapon_info) == "table" and ctx.state.weapon_info)
			or (type(ctx.settings) == "table" and type(ctx.settings.weapon_info) == "table" and ctx.settings.weapon_info)

		if type(cur_wi) ~= "table" then
			return
		end

		local rec = patched_weapons[wunit]

		if not rec then
			rec = {
				base_settings = ctx.settings,
				base_wi = cur_wi,
				base_range = sctx and type(sctx.state) == "table" and sctx.state.range or cur_wi.range,
				base_min_range = sctx and type(sctx.state) == "table" and sctx.state.min_range_from_owner or cur_wi.min_range_from_owner,
				base_max_range = sctx and type(sctx.state) == "table" and sctx.state.max_range_from_owner or cur_wi.max_range_from_owner,
				perk_key = nil,
				rm_full_done = false,
			}
			patched_weapons[wunit] = rec
		end

		local want_rm = do_rm_full == true and not rec.rm_full_done
		local perk_key = tostring(perk_name or "") .. "|" .. (is_support and "sup" or "std")

		if rec.perk_key == perk_key and not want_rm then
			return
		end

		-- 激光瞄准模块仅对直射武器（firearm / beamweapon）生效，抛物线/喷射/电弧类武器不生效
		local is_laser = (perk_name == "perk_lasersight") and is_direct_fire_comp(cname)
		local crit_mult = is_support and 1.75 or 1.25
		local wi = shallow_copy(rec.base_wi)

		-- 激光瞄准模块：直射战备武器暴击伤害+75%（x1.75）、直射主/副武器暴击伤害+25%（x1.25）、射程+50%（x1.5）
		if is_laser then
			if type(wi.power_crit) == "number" then
				wi.power_crit = wi.power_crit * crit_mult
			end

			if type(wi.range) == "number" then
				wi.range = wi.range * 1.5
			end

			if type(wi.min_range) == "number" then
				wi.min_range = wi.min_range * 1.5
			end

			if type(wi.max_range) == "number" then
				wi.max_range = wi.max_range * 1.5
			end
		end

		if type(rec.base_settings) == "table" then
			local ns = shallow_copy(rec.base_settings)

			ns.weapon_info = wi
			ctx.settings = ns
		end

		ctx.state.weapon_info = wi

		if sctx and type(sctx.state) == "table" then
			local sst = sctx.state
			local em = state and state.entity_manager
			local comp = em and em.components and em.components[cname]

			sst.weapon_info = wi

			if cname == "firearm" then
				-- FirearmComponent 射程用 range_multiplier，暴击伤害在 remake_raycast 闭包里读 sst.weapon_info
				if is_laser then
					pcall(EntityAux.queue_command_slave, wunit, "firearm", "set_range_multiplier", 1.5)
				else
					pcall(EntityAux.queue_command_slave, wunit, "firearm", "reset_range_multiplier")
				end

				if comp and type(comp.remake_raycast) == "function" then
					pcall(comp.remake_raycast, comp, wunit, sctx)
				end
			elseif cname == "beamweapon" then
				if type(rec.base_range) == "number" then
					sst.range = rec.base_range * (is_laser and 1.5 or 1.0)
				end

				-- 重建 shoot_beam_callback 射线闭包，使 power_crit 加成立刻生效
				if comp and comp.world_proxy and type(WeaponUtility) == "table" and type(WeaponUtility.shoot_beam_callback) == "function" then
					pcall(function()
						local world = comp.world_proxy:get_world()
						local pw = World.physics_world(world)
						local gl = comp.creation_context and comp.creation_context.generated_level
						local marksman = gl and gl.provinggrounds_params and gl.provinggrounds_params.sub_modifier == "marksman" or false
						local cb = WeaponUtility.shoot_beam_callback(wunit, sctx, comp, sst.ray_source_offset, EntityAux.owned(wunit), wi, nil, nil, marksman)

						sst.raycast_slave = PhysicsWorld.make_raycast(pw, cb, "all", "collision_filter", "damage_ray")
					end)
				end
			end
		end

		-- 装填大师：出生武器直接满备弹
		if want_rm then
			rec.rm_full_done = true
			fill_weapon_full_ammo(state, wunit)
		end

		rec.perk_key = perk_key
	end

	-- ----------------------------------------------------------------------
	-- 1B. 激光瞄准模块：激光瞄准单位绿色战备优先攻击
	-- ----------------------------------------------------------------------
	local laser_marked = {} -- player_unit -> { target = enemy_unit, ttl = sec }
	local laser_scan_cd = 0

	local function update_laser_priority_targets(state, dt)
		-- 衰减已有标记
		for pu, rec in pairs(laser_marked) do
			rec.ttl = rec.ttl - dt

			if rec.ttl <= 0 or not Unit.alive(pu) or not Unit.alive(rec.target) then
				laser_marked[pu] = nil
			else
				local hst = EntityAux.has_component(rec.target, "health") and EntityAux.state(rec.target, "health")

				if type(hst) == "table" and hst.is_dead then
					laser_marked[pu] = nil
				end
			end
		end

		local wp = state and state.world_proxy
		local world = wp and wp.get_world and wp:get_world()
		local pw = world and World.physics_world and World.physics_world(world)

		laser_scan_cd = laser_scan_cd - dt

		if pw and laser_scan_cd <= 0 then
			laser_scan_cd = 0.06

			for _, p in pairs(state.players or {}) do
				local go = p.player_go
				local ok, unit = pcall(function()
					return go and go:exists() and go:owned() and go:get("avatar_unit")
				end)

				if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "character")
						and get_perk(unit, state) == "perk_lasersight" then
					local cst = EntityAux.state_master(unit, "character")

					if type(cst) == "table" and cst.is_aiming and not cst.is_seated then
						-- 仅持有直射武器时延长可见激光红线长度（+50%）；抛物线/喷射/电弧武器保持原长度
						local s_inv = EntityAux.has_component(unit, "inventory") and EntityAux.state(unit, "inventory")

						if type(s_inv) == "table" and type(s_inv.perk_context) == "table" then
							local cur_w = cst.current_weapon or s_inv.current_weapon
							local cur_cname = (cur_w and Unit.alive(cur_w)) and select(1, get_weapon_comp(state, cur_w)) or nil

							s_inv.perk_context.range_multiplier = is_direct_fire_comp(cur_cname) and 1.5 or 1.0
						end

						pcall(function()
							local rot = Unit.world_rotation(unit, 0)
							local fwd = Quaternion.forward(rot)
							local from = Unit.world_position(unit, 0) + Vector3(0, 0, 1.35) + fwd * 0.6
							local hits = PhysicsWorld.immediate_raycast(pw, from, fwd, 75, "all", "collision_filter", "damage_ray")

							if type(hits) == "table" then
								for _, h in ipairs(hits) do
									local actor = h[4]
									local hu = actor and Actor.unit(actor)

									if hu and hu ~= unit and Unit.alive(hu) then
										if EntityAux.has_component(hu, "enemy") and EntityAux.has_component(hu, "health") then
											local hst = EntityAux.state(hu, "health")

											if type(hst) == "table" and not hst.is_dead then
												laser_marked[unit] = { target = hu, ttl = 0.45 }
											end

											break
										elseif not EntityAux.has_component(hu, "health") then
											-- 碰到墙体/掩体停止，忽略友方潜兵继续穿透
											break
										end
									end
								end
							end
						end)
					end
				end
			end
		end

		-- 若有有效激光标记目标，让射程内的我方绿色炮台优先锁定
		local targets = {}

		for _, rec in pairs(laser_marked) do
			if rec.target and Unit.alive(rec.target) then
				targets[#targets + 1] = rec.target
			end
		end

		if #targets == 0 then
			return
		end

		local em = state.entity_manager
		local tg = em and em.component_name_to_contexts and em.component_name_to_contexts.turret

		if type(tg) ~= "table" or type(tg.master) ~= "table" then
			return
		end

		for tunit, tctx in pairs(tg.master) do
			if Unit.alive(tunit) and type(tctx) == "table" and type(tctx.state) == "table" then
				local tst = tctx.state
				local ti = tst.turret_info or (tctx.settings and tctx.settings.turret_info)
				local max_r = (type(ti) == "table" and tonumber(ti.check_for_enemies_radius)) or 16
				local okp, tpos = pcall(Unit.world_position, tunit, 0)

				if okp and tpos then
					local best_t, best_d, best_rad = nil, math.huge, 0.5

					for _, enemy_u in ipairs(targets) do
						local oke, epos = pcall(Unit.world_position, enemy_u, 0)

						if oke and epos then
							local ok_s, es = pcall(function()
								return LuaSettingsManager:get_settings_by_unit(enemy_u)
							end)
							local erad = (ok_s and type(es) == "table" and tonumber(es.unit_radius)) or 0.5
							local dist = Vector3.distance(tpos, epos)

							if dist <= max_r + erad and dist < best_d then
								best_t = enemy_u
								best_d = dist
								best_rad = erad
							end
						end
					end

					if best_t then
						tst.target_unit = best_t
						tst.target_unit_radius = best_rad
					end
				end
			end
		end
	end

	-- ----------------------------------------------------------------------
	-- 2. 重型护甲：移除减速 + 免疫击倒 + 受到伤害减免 50%
	-- ----------------------------------------------------------------------
	local function restore_heavy_armor_speed(unit)
		if not unit or not Unit.alive(unit) then
			return
		end

		pcall(function()
			local settings = LuaSettingsManager:get_settings_by_unit(unit)
			local max_sprint = type(settings) == "table" and settings.character_info and settings.character_info.move_speed_sprint_max

			if type(max_sprint) == "number" and max_sprint > 0 then
				EntityAux.queue_command_master(unit, "character", "move_speed_sprint_max", max_sprint)
			end
		end)
	end

	local function hook_heavy_armor_and_melee()
		-- 2A) 移除重型护甲减速（覆写 PerkSettings.perk_heavy_armor.setup_master）
		local ps = rawget(_G, "PerkSettings")

		if type(ps) == "table" and type(ps.perk_heavy_armor) == "table"
				and type(ps.perk_heavy_armor.setup_master) == "function"
				and not rawget(ps.perk_heavy_armor, "_hb_bp_noslow") then
			local orig_ha = ps.perk_heavy_armor.setup_master

			ps.perk_heavy_armor.setup_master = function(unit, ...)
				local res = { orig_ha(unit, ...) }

				if active() then
					restore_heavy_armor_speed(unit)
				end

				return unpack(res)
			end
			ps.perk_heavy_armor._hb_bp_noslow = true
		end

		-- 2B) 免疫击倒：拦截 CharacterComponent.command_master("do_knockdown")
		local cc = rawget(_G, "CharacterComponent")

		if type(cc) == "table" and type(cc.command_master) == "function" and not rawget(cc, "_hb_bp_kd") then
			local orig_cc = cc.command_master

			cc.command_master = function(self, unit, ctx, command_name, data, ...)
				if active() and command_name == "do_knockdown" and unit and Unit.alive(unit)
						and get_perk(unit, game_state()) == "perk_heavy_armor" then
					return
				end

				return orig_cc(self, unit, ctx, command_name, data, ...)
			end
			cc._hb_bp_kd = true
		end

		-- 2B-2) 免疫击倒：拦截 StatusSettings.knockdown.activate_master
		local ss = rawget(_G, "StatusSettings")

		if type(ss) == "table" and type(ss.knockdown) == "table"
				and type(ss.knockdown.activate_master) == "function"
				and not rawget(ss.knockdown, "_hb_bp_kd") then
			local orig_kd = ss.knockdown.activate_master

			ss.knockdown.activate_master = function(unit, status_comp, inst, ...)
				if active() and unit and Unit.alive(unit) and get_perk(unit, game_state()) == "perk_heavy_armor" then
					if type(inst) == "table" then
						inst.remove = true
					end

					return
				end

				return orig_kd(unit, status_comp, inst, ...)
			end
			ss.knockdown._hb_bp_kd = true
		end

		-- 2C) 重型护甲受到伤害减免 50%：
		-- 在 HealthComponent.calculate_damage 计算完护甲减免后对最终伤害 x0.5，同时在 request_do_damage 中对远端友伤也 x0.5
		local hc = rawget(_G, "HealthComponent")

		if type(hc) == "table" and type(hc.calculate_damage) == "function" and not rawget(hc, "_hb_bp_calc_dmg") then
			local orig_calc = hc.calculate_damage

			hc.calculate_damage = function(unit, power, armorignore, armorpiercing, angle_inc, angle_hit, dt, ignore_armor, is_crit, ...)
				local dmg, zone, penetrated = orig_calc(unit, power, armorignore, armorpiercing, angle_inc, angle_hit, dt, ignore_armor, is_crit, ...)

				if active() and type(dmg) == "number" and dmg > 0 and unit and Unit.alive(unit)
						and EntityAux.has_component(unit, "character")
						and get_perk(unit, game_state()) == "perk_heavy_armor" then
					dmg = dmg * 0.5
				end

				return dmg, zone, penetrated
			end
			hc._hb_bp_calc_dmg = true
		end

		if type(hc) == "table" and type(hc.command_master) == "function" and not rawget(hc, "_hb_bp_dmg") then
			local orig_cmd = hc.command_master

			hc.command_master = function(self, unit, ctx, command_name, data, ...)
				if active() and command_name == "request_do_damage" and type(data) == "table"
						and unit and Unit.alive(unit) and EntityAux.owned(unit)
						and EntityAux.has_component(unit, "character")
						and get_perk(unit, game_state()) == "perk_heavy_armor"
						and type(data.damage_hitpoints) == "number" then
					data = shallow_copy(data)
					data.damage_hitpoints = data.damage_hitpoints * 0.5
				end

				return orig_cmd(self, unit, ctx, command_name, data, ...)
			end
			hc._hb_bp_dmg = true
		end

		-- 3A) 有力的臂膀：原版已给 +50 近战伤害，开启更好的战略配备后再额外 +50（总 extra_melee_power = 100）
		if type(ps) == "table" and type(ps.perk_strong_arm) == "table"
				and type(ps.perk_strong_arm.setup_master) == "function"
				and not rawget(ps.perk_strong_arm, "_hb_bp_sa") then
			local orig_sa = ps.perk_strong_arm.setup_master

			ps.perk_strong_arm.setup_master = function(unit, ...)
				local res = { orig_sa(unit, ...) }

				if active() and unit and Unit.alive(unit) then
					pcall(EntityAux.queue_command_master, unit, "character", "strong_arm_melee_upgrade", 100)
				end

				return unpack(res)
			end
			ps.perk_strong_arm._hb_bp_sa = true
		end

		-- 3B) 有力的臂膀：近战受击判定增至 2 个目标（最多一次打两个）
		local mc = rawget(_G, "MeleeComponent")

		if type(mc) == "table" and type(mc.overlap_callback) == "function" and not rawget(mc, "_hb_bp_melee2") then
			local orig_ov = mc.overlap_callback

			mc.overlap_callback = function(self, ctx_pair, actors)
				if not active() or type(ctx_pair) ~= "table" or type(actors) ~= "table" then
					return orig_ov(self, ctx_pair, actors)
				end

				local m_unit, m_ctx = unpack(ctx_pair)
				local st = type(m_ctx) == "table" and m_ctx.state
				local wielder = type(st) == "table" and st.wielder

				if not wielder or not Unit.alive(wielder) or get_perk(wielder, game_state()) ~= "perk_strong_arm" then
					return orig_ov(self, ctx_pair, actors)
				end

				local minfo = st.melee_info

				if st.special_attack and type(minfo) == "table" and type(minfo.special_attacks) == "table" then
					minfo = minfo.special_attacks[st.special_attack]
				end

				if type(minfo) ~= "table" or minfo.hit_all then
					return orig_ov(self, ctx_pair, actors)
				end

				if st.special_attack then
					st.special_attack = nil
				end

				local ok_pos, origin = pcall(Unit.world_position, m_unit, 0)
				local ok_rot, rot = pcall(Unit.world_rotation, m_unit, 0)

				if not ok_pos or not ok_rot then
					return orig_ov(self, ctx_pair, actors)
				end

				local fwd = Quaternion.forward(rot)

				if EntityAux.has_component(wielder, "character") then
					local cst = EntityAux.state(wielder, "character")

					if type(cst) == "table" and type(cst.extra_melee_power) == "number" then
						st.extra_melee_power = math.max(cst.extra_melee_power, 100)
					end
				end

				local dmg_data = {
					power = (minfo.power or 50) + (st.extra_melee_power or 100),
					armorpiercing = minfo.armorpiercing,
					angle_incidence = 0,
					hit_status_effects = minfo.hit_status_effects,
					ignore_status_effects_if_no_damage = minfo.ignore_status_effects_if_no_damage,
					owner_unit = wielder or m_unit,
					attacker_unit = m_unit,
					damage_type = "melee",
				}

				local seen = {}
				local candidates = {}

				for _, actor in ipairs(actors) do
					local hu = actor and Actor.unit(actor)

					if hu and Unit.alive(hu) and not seen[hu] and hu ~= m_unit and hu ~= wielder
							and EntityAux.has_component(hu, "health") then
						local skip = minfo.ignore_components and EntityAux.has_component_any(hu, unpack(minfo.ignore_components))

						if not skip then
							seen[hu] = true

							local ok_h, hpos = pcall(Unit.world_position, hu, 0)

							if ok_h and hpos then
								local delta = hpos - origin
								local dir = Vector3.normalize(delta)
								local dot = Vector3.dot(dir, fwd)
								local score = Vector3.length(delta) - dot

								candidates[#candidates + 1] = {
									unit = hu,
									pos = hpos,
									score = score,
								}
							end
						end
					end
				end

				table.sort(candidates, function(a, b)
					return a.score < b.score
				end)

				local hit_count = math.min(2, #candidates)

				for i = 1, hit_count do
					local c = candidates[i]

					self:do_damage(shallow_copy(dmg_data), origin, c.unit, c.pos)
					st.melee_hit = true
				end
			end
			mc._hb_bp_melee2 = true
		end
	end

	-- ----------------------------------------------------------------------
	-- 4. 精准呼叫：呼叫时间降低 50%；有 CD 的蓝色战备选 1 个局内给 2 个且独立算 CD
	-- ----------------------------------------------------------------------
	local function duplicate_blue_cd_stratagems(unit, state, inv_comp)
		if not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
			return
		end

		local inv = EntityAux.state_master(unit, "inventory")

		if type(inv) ~= "table" or type(inv.stratagems) ~= "table" or inv._hb_prec_duped then
			return
		end

		local new_list = {}
		local added = 0

		for _, s in ipairs(inv.stratagems) do
			new_list[#new_list + 1] = s

			if type(s) == "table" and s.id ~= nil then
				local def = s.loadout_info

				if type(def) ~= "table" and type(LoadoutSettings) == "table" and type(LoadoutSettings.stratagems) == "table" then
					def = LoadoutSettings.stratagems[s.id]
				end

				if type(def) == "table" and def.stratagem_type == "supply" and (tonumber(def.cooldown_time) or 0) > 0 then
					local dup = {
						id = s.id,
						cooldown_timer = 0,
						uses_left = s.uses_left,
						upgrade_value = s.upgrade_value or 0,
						loadout_info = s.loadout_info or def,
					}

					if inv_comp and type(inv_comp.set_protected) == "function" then
						pcall(inv_comp.set_protected, inv_comp, dup, "cooldown_timer", 0)

						if dup.uses_left ~= nil then
							pcall(inv_comp.set_protected, inv_comp, dup, "uses_left", dup.uses_left)
						end
					end

					new_list[#new_list + 1] = dup
					added = added + 1
				end
			end
		end

		inv._hb_prec_duped = true

		if added > 0 then
			inv.stratagems = new_list
			inv.dirty = true

			-- 同步本机 slave 槽位（确保 HUD 立即完整渲染两个独立图标与倒计时）
			local s_inv = EntityAux.state(unit, "inventory")

			if type(s_inv) == "table" and s_inv ~= inv then
				local s_list = {}

				for i, entry in ipairs(new_list) do
					s_list[i] = {
						id = entry.id,
						cooldown_timer = entry.cooldown_timer or 0,
						uses_left = entry.uses_left,
						upgrade_value = entry.upgrade_value or 0,
						loadout_info = entry.loadout_info,
					}
				end

				s_inv.stratagems = s_list
			end

			-- 同步联机队友端
			if inv_comp and type(inv_comp.trigger_rpc_event_to_others) == "function" then
				for i, entry in ipairs(new_list) do
					pcall(inv_comp.trigger_rpc_event_to_others, inv_comp, "rpc_stratagem_info", unit, i, entry.id, entry.upgrade_value or 0, entry.cooldown_timer or 0)
				end
			end

			log("precision_call_in: duplicated " .. tostring(added) .. " blue cooldown stratagem(s)")
		end
	end

	local function hook_precision_call_in()
		-- 4A) 呼叫时间严格降低 50%（覆盖原版 -1s，并同步 extra_activation_time 使 HUD 倒计时与客机显示同样减半）
		local sc = rawget(_G, "StratagemComponent")

		if type(sc) == "table" and type(sc.setup_master) == "function" and not rawget(sc, "_hb_bp_prec") then
			local orig_sm = sc.setup_master

			sc.setup_master = function(self, unit, ctx, data, ...)
				local res = { orig_sm(self, unit, ctx, data, ...) }

				if active() and type(ctx) == "table" and type(ctx.state) == "table" and not self.infinite_ammo then
					local st = ctx.state
					local owner = st.owner_unit or (type(data) == "table" and data.owner_unit)

					if owner and Unit.alive(owner) and get_perk(owner, game_state()) == "perk_precision_call_in"
							and type(st.stratagem_info) == "table" and type(st.stratagem_info.activation_time) == "number" then
						local base_t = st.stratagem_info.activation_time
						local half_t = math.max(0.1, base_t * 0.5)

						st.extra_activation_time = half_t - base_t
						st.activation_time = half_t
					end
				end

				return unpack(res)
			end
			sc._hb_bp_prec = true
		end

		-- 4B) 有 CD 蓝战备选 1 给 2（Hook InventoryComponent.set_loadout）
		local ic = rawget(_G, "InventoryComponent")

		if type(ic) == "table" and type(ic.set_loadout) == "function" and not rawget(ic, "_hb_bp_prec_dup") then
			local orig_sl = ic.set_loadout

			ic.set_loadout = function(self, unit, ctx, loadout_data, ...)
				local res = { orig_sl(self, unit, ctx, loadout_data, ...) }

				if active() and unit and Unit.alive(unit) then
					pcall(function()
						local gs = game_state()
						local pk = get_perk(unit, gs)

						-- set_loadout 先于 apply_spawned_loadouts 执行：同时从 BetterLoadout 与 ctx.state.perk 查真实天赋
						if pk == nil then
							local bl = rawget(_G, "BetterLoadout")
							local pad = type(loadout_data) == "table" and loadout_data.pad_number

							if pad ~= nil and type(bl) == "table" and type(bl.resolve_player_selection) == "function" then
								pk = bl.resolve_player_selection(pad)
							end

							if pk == nil and type(ctx) == "table" and type(ctx.state) == "table"
									and type(ctx.state.perk) == "number" and ctx.state.perk > 0
									and type(LoadoutSettings) == "table" and type(LoadoutSettings.perks) == "table"
									and LoadoutSettings.perks[ctx.state.perk] then
								pk = LoadoutSettings.perks[ctx.state.perk].name
							end
						end

						if pk == "perk_precision_call_in" then
							duplicate_blue_cd_stratagems(unit, gs, self)
						end
					end)
				end

				return unpack(res)
			end
			ic._hb_bp_prec_dup = true
		end
	end

	-- ----------------------------------------------------------------------
	-- 5. 装填大师：自叫支援武器/弹药包/出生武器落地直接满备弹 + 载具背补给包为机枪/机炮类重新装填
	-- ----------------------------------------------------------------------
	local function hook_rm_stratagem_drops()
		-- 5A) 自己呼叫的支援武器拾取物（WeaponPickupComponent.setup_master(self, unit, ctx, data)）：落地直接满备弹
		local wp = rawget(_G, "WeaponPickupComponent")

		if type(wp) == "table" and type(wp.setup_master) == "function" and not rawget(wp, "_hb_bp_rm") then
			local orig = wp.setup_master

			wp.setup_master = function(self, unit, ctx, data, ...)
				local res = { orig(self, unit, ctx, data, ...) }

				if active() and unit and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table"
						and type(data) == "table" and data.owner_unit then
					pcall(function()
						local st = game_state()
						local owner = data.owner_unit

						if Unit.alive(owner) and get_perk(owner, st) == "perk_reload_master" then
							local s = LoadoutSettings.get_upgraded_settings(unit, data.upgrade_value)
							local wi = type(s) == "table" and s.weapon_info
							local max_m = type(wi) == "table" and tonumber(wi.magazines_max)

							if max_m and max_m > 0 and (tonumber(ctx.state.num_mags) or 0) < max_m then
								ctx.state.num_mags = max_m
								ctx.state.dirty = true
							end
						end
					end)
				end

				return unpack(res)
			end
			wp._hb_bp_rm = true
		end

		-- 5B) 自己呼叫的弹药背包拾取物（BackpackPickupComponent.setup_master(self, unit, ctx, data)）：落地直接满格
		local bp = rawget(_G, "BackpackPickupComponent")

		if type(bp) == "table" and type(bp.setup_master) == "function" and not rawget(bp, "_hb_bp_rm") then
			local orig = bp.setup_master

			bp.setup_master = function(self, unit, ctx, data, ...)
				local res = { orig(self, unit, ctx, data, ...) }

				if active() and unit and Unit.alive(unit) and type(ctx) == "table" and type(ctx.state) == "table"
						and type(data) == "table" and data.owner_unit then
					pcall(function()
						local st = game_state()
						local owner = data.owner_unit

						if Unit.alive(owner) and get_perk(owner, st) == "perk_reload_master" then
							local s = LoadoutSettings.get_upgraded_settings(unit, data.upgrade_value)
							local bi = type(s) == "table" and s.backpack_info
							local max_u = type(bi) == "table" and tonumber(bi.num_uses_max)

							if max_u and max_u > 0 and (tonumber(ctx.state.num_uses) or 0) < max_u then
								ctx.state.num_uses = max_u
								ctx.state.dirty = true
							end
						end
					end)
				end

				return unpack(res)
			end
			bp._hb_bp_rm = true
		end
	end

	-- 检查潜兵是否背着补给背包且剩余格数 >= 1，返回 (backpack_unit, state, count_key)
	local function find_ammo_backpack(unit)
		local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state_master(unit, "inventory")
		local bp = type(inv) == "table" and (inv.backpack or inv.backpack_unit)

		if not bp or not Unit.alive(bp) or not EntityAux.has_component(bp, "ammo_backpack") then
			return nil
		end

		-- 只认真正的补给背包（wep_ammo_backpack_01 / equipment_shield 等自用补给包），排除无后座/突击队弹药包
		local bpath = unit_path_of(bp)

		if bpath:find("rpg_backpack") or bpath:find("missile_launcher_backpack") then
			return nil
		end

		local ast = EntityAux.state_master(bp, "ammo_backpack")

		if type(ast) ~= "table" then
			return nil
		end

		for _, k in ipairs({ "num_uses", "ammo", "num_ammo", "uses", "count" }) do
			if type(ast[k]) == "number" then
				if ast[k] >= 1 then
					return bp, ast, k
				else
					return nil
				end
			end
		end

		return nil
	end

	local function is_exosuit_vehicle(vunit)
		local vp = unit_path_of(vunit)

		if vp:find("mechsuit") or vp:find("exosuit") then
			return true
		end

		local vst = EntityAux.has_component(vunit, "vehicle") and EntityAux.state_master(vunit, "vehicle")
		local vi = type(vst) == "table" and vst.vehicle_info

		return type(vi) == "table" and vi.vehicle_type == "exosuit"
	end

	-- 判定载具武器是否为装填大师可补弹武器（机枪、机炮、HAV主炮与重步者喷火器；排除重步者 90mm 大炮、壁垒主炮与导弹）
	local function is_mg_or_autocannon_weapon(wunit)
		local wp = unit_path_of(wunit)

		if wp:find("mechsuit_01") then
			-- EXO-44 践踏者本体的 firearm 即为转管机枪
			return true
		end

		if wp:find("mechsuit_03_flamethrower") then
			-- EXO-51 重步者：仅允许装填喷火器，明确排除 mechsuit_03_cannon 大炮
			return true
		end

		if wp:find("autocannon") or wp:find("minigun") or wp:find("machinegun")
				or wp:find("infantryvehicle_main_turret") or wp:find("infantryvehicle_cannon_turret") then
			return true
		end

		return false
	end

	-- 收集载具/机甲上所有本机可由装填大师补弹的武器单位（机枪/机炮/HAV主炮/重步者喷火器；兼容驾驶位与 2~4 号炮手位）
	local function get_vehicle_mg_autocannons(vunit)
		local out = {}
		local seen = {}

		local function add_if_valid(wu)
			if wu and Unit.alive(wu) and not seen[wu] and EntityAux.owned(wu)
					and (EntityAux.has_component(wu, "firearm") or EntityAux.has_component(wu, "flameweapon"))
					and is_mg_or_autocannon_weapon(wu) then
				seen[wu] = true
				out[#out + 1] = wu
			end
		end

		-- 1) 机甲本体自带的转管机枪（EXO-44）
		add_if_valid(vunit)

		-- 2) seat 组件 slave state 的 seat_weapon_units（含 APC 主炮/侧机枪、HAV 主炮/侧机枪、摩托边斗机枪、壁垒同轴机枪、EXO-48 双机炮、EXO-51 喷火器）
		local sst = EntityAux.has_component(vunit, "seat") and EntityAux.state(vunit, "seat")

		if type(sst) == "table" and type(sst.seat_weapon_units) == "table" then
			for _, wu in pairs(sst.seat_weapon_units) do
				if type(wu) == "table" then
					for _, sub in pairs(wu) do
						add_if_valid(sub)
					end
				else
					add_if_valid(wu)
				end
			end
		end

		return out
	end

	local function weapon_needs_ammo(state, wunit)
		local _, ctx = get_weapon_comp(state, wunit)
		local st = ctx and ctx.state

		if type(st) ~= "table" then
			return false
		end

		local wi = st.weapon_info or (ctx.settings and ctx.settings.weapon_info)
		local cap = tonumber(st.magazine_capacity) or (type(wi) == "table" and tonumber(wi.magazine_capacity))
		local cur = tonumber(st.rounds) or tonumber(st.ammo)

		if cap and cur then
			return cur < cap - 0.01
		end

		return false
	end

	local function refill_vehicle_mg_autocannons(state, weapons)
		for _, wu in ipairs(weapons) do
			if wu and Unit.alive(wu) and EntityAux.owned(wu) then
				local cname, ctx = get_weapon_comp(state, wu)

				if cname and ctx and type(ctx.state) == "table" then
					local st = ctx.state
					local wi = st.weapon_info or (ctx.settings and ctx.settings.weapon_info)
					local cap = tonumber(st.magazine_capacity) or (type(wi) == "table" and tonumber(wi.magazine_capacity))
					local max_m = (type(st.magazines_max) == "number" and st.magazines_max > 0 and st.magazines_max)
						or (type(wi) == "table" and tonumber(wi.magazines_max)) or nil

					-- 通过 set_ammo 命令安全写入受保护字段 rounds / num_mags（兼容 firearm 与 flameweapon）
					if cap and cap > 0 then
						pcall(EntityAux.queue_command_master, wu, cname, "set_ammo", {
							num_rounds = cap,
							num_mags = (max_m and max_m > 0) and max_m or nil,
							infinite_mags = st.infinite_mags,
						})
					end
				end
			end
		end
	end

	BP.veh_reloads = BP.veh_reloads or {}

	local function read_reload_pressed(player)
		local ok, pressed = pcall(function()
			local pad = type(player) == "table" and player.pad_number

			if pad == _G.KEYBOARD_MOUSE_PAD_NUMBER or pad == 0 then
				if rawget(_G, "Keyboard") and Keyboard.pressed then
					local r_idx = Keyboard.button_index and Keyboard.button_index("r")

					if r_idx and Keyboard.pressed(r_idx) then
						return true
					end
				end
			end

			local pad_obj = (pad == 1 and rawget(_G, "Pad1"))
				or (pad == 2 and rawget(_G, "Pad2"))
				or (pad == 3 and rawget(_G, "Pad3"))
				or (pad == 4 and rawget(_G, "Pad4"))
				or rawget(_G, "Pad1")

			if pad_obj and pad_obj.pressed then
				local x_idx = pad_obj.button_index and pad_obj.button_index("x")

				if x_idx and pad_obj.pressed(x_idx) then
					return true
				end
			end

			return false
		end)

		return ok and pressed == true
	end

	-- ----------------------------------------------------------------------
	-- 6. 机动车驾驶证（全面修复）：启动/停止加速度 +100%（x2），所有载具移动速度 +50%（x1.5）
	-- ----------------------------------------------------------------------
	local driver_saved = setmetatable({}, { __mode = "k" }) -- vunit -> { base_vi, boosted_vi, active }

	local function apply_driver_boost(vunit, vctx, enable)
		local vst = vctx.state

		if type(vst) ~= "table" or type(vst.vehicle_info) ~= "table" then
			return
		end

		local rec = driver_saved[vunit]

		if enable then
			if not rec then
				local base_vi = vst.vehicle_info
				local nvi = shallow_copy(base_vi)

				if type(nvi.move_speed) == "number" then
					nvi.move_speed = nvi.move_speed * 1.5
				end

				if type(nvi.acceleration) == "number" then
					nvi.acceleration = nvi.acceleration * 2.0
				end

				if type(nvi.deceleration) == "number" then
					nvi.deceleration = nvi.deceleration * 2.0
				end

				if type(nvi.deceleration_sideward) == "number" then
					nvi.deceleration_sideward = nvi.deceleration_sideward * 2.0
				end

				rec = {
					base_vi = base_vi,
					boosted_vi = nvi,
					active = false,
				}
				driver_saved[vunit] = rec
			end

			local nvi = rec.boosted_vi

			if not rec.active or vst.vehicle_info ~= nvi then
				vst.vehicle_info = nvi

				if type(nvi.acceleration) == "number" then
					pcall(EntityAux.queue_command_master, vunit, "mover", "acceleration", nvi.acceleration)
				end

				if type(nvi.deceleration) == "number" then
					pcall(EntityAux.queue_command_master, vunit, "mover", "deceleration", nvi.deceleration)
				end

				if type(nvi.deceleration_sideward) == "number" then
					pcall(EntityAux.queue_command_master, vunit, "mover", "deceleration_sideward", nvi.deceleration_sideward)
				end

				rec.active = true
			end

			-- 驾驶态（ApcStateDefault / BikeStateDefault / ExosuitStateDefault）实时保持 1.5 倍移速
			local cur_st = vst.current_state
			local st_name = type(cur_st) == "table" and tostring(cur_st.name or "") or ""
			local in_drive = st_name:find("Default") ~= nil or (type(vst.wanted_move_speed) == "number" and vst.wanted_move_speed > 0)

			if in_drive and type(nvi.move_speed) == "number" then
				vst.wanted_move_speed = nvi.move_speed
			end
		elseif rec and rec.active then
			local bvi = rec.base_vi

			vst.vehicle_info = bvi

			if type(bvi.acceleration) == "number" then
				pcall(EntityAux.queue_command_master, vunit, "mover", "acceleration", bvi.acceleration)
			end

			if type(bvi.deceleration) == "number" then
				pcall(EntityAux.queue_command_master, vunit, "mover", "deceleration", bvi.deceleration)
			end

			if type(bvi.deceleration_sideward) == "number" then
				pcall(EntityAux.queue_command_master, vunit, "mover", "deceleration_sideward", bvi.deceleration_sideward)
			end

			if type(vst.wanted_move_speed) == "number" and vst.wanted_move_speed > 0 and type(bvi.move_speed) == "number" then
				vst.wanted_move_speed = bvi.move_speed
			end

			rec.active = false
		end
	end

	local function update_vehicles_and_reloads(state, dt)
		local active_drivers = {} -- vunit -> true

		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:owned() and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "character") then
				local cst = EntityAux.state_master(unit, "character")
				local perk = get_perk(unit, state)
				-- 引擎真实字段名：cst.current_seat_unit
				local vunit = type(cst) == "table" and cst.current_seat_unit

				-- 实时维护手持武器天赋增益（激光瞄准 / 装填大师落地满备弹）
				local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state_master(unit, "inventory")

				if type(inv) == "table" then
					for _, slot in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
						local wu = inv[slot]

						if wu and Unit.alive(wu) then
							-- 出生主/副武器满备弹；自己呼叫的支援武器已在 WeaponPickupComponent 落地时自动满备弹
							local is_rm_spawn = (perk == "perk_reload_master") and (slot ~= "support_weapon")

							apply_weapon_perk_mods(state, wu, perk, is_rm_spawn, slot == "support_weapon")
						end
					end
				end

				-- 若正在载具/机甲中
				if vunit and Unit.alive(vunit) and EntityAux.has_component(vunit, "vehicle") then
					local sst = EntityAux.has_component(vunit, "seat") and EntityAux.state(vunit, "seat")
					-- 引擎真实驾驶位字段：seat.seated_units[1]（读 slave state 兼容客机与炮手位）
					local is_driver = type(sst) == "table" and type(sst.seated_units) == "table" and (sst.seated_units[1] == unit)

					-- 机动车驾驶证：仅驾驶位生效
					if perk == "perk_driver_license" and is_driver then
						active_drivers[vunit] = true
					end

					-- 装填大师：在载具/机甲中背负补给包时，按 R 为机枪与机炮类武器装填
					if perk == "perk_reload_master" then
						local rl = BP.veh_reloads[unit]
						local weapons = get_vehicle_mg_autocannons(vunit)
						local bp = find_ammo_backpack(unit)

						if rl and rl.vehicle == vunit then
							if not bp or #weapons == 0 then
								BP.veh_reloads[unit] = nil
							else
								rl.remain = rl.remain - dt

								for _, wu in ipairs(weapons) do
									local cname, wctx = get_weapon_comp(state, wu)

									if wctx and type(wctx.state) == "table" then
										if type(wctx.state.fire_timer) == "number" then
											wctx.state.fire_timer = math.max(wctx.state.fire_timer, 0.25)
										elseif cname == "flameweapon" then
											wctx.state.firing_auto = false
											wctx.state.firing_single = false
											pcall(EntityAux.queue_command_master, wu, "flameweapon", "firing_auto", false)
										end
									end
								end

								if rl.remain <= 0 then
									-- 使用引擎原生 backpack_used 命令，同步扣减 num_uses / float_num_uses 与外观可见性
									pcall(EntityAux.queue_command_master, bp, "ammo_backpack", "backpack_used", 1)
									refill_vehicle_mg_autocannons(state, weapons)
									BP.veh_reloads[unit] = nil
									log("reload_master: refilled vehicle MG/autocannon ammo, consumed 1 supply pack")
								end
							end
						elseif bp and #weapons > 0 and read_reload_pressed(p) then
							local any_need = false

							for _, wu in ipairs(weapons) do
								if weapon_needs_ammo(state, wu) then
									any_need = true

									break
								end
							end

							if any_need then
								local exo = is_exosuit_vehicle(vunit)
								local dur = exo and 8.0 or 10.0

								BP.veh_reloads[unit] = {
									vehicle = vunit,
									remain = dur,
									total = dur,
									is_exo = exo,
								}
								log("reload_master: started " .. tostring(dur) .. "s MG/autocannon reload")
							end
						end
					else
						BP.veh_reloads[unit] = nil
					end
				else
					BP.veh_reloads[unit] = nil
				end
			end
		end

		-- 对本机持有的载具 master 应用 / 还原机动车驾驶证加成
		local em = type(state) == "table" and state.entity_manager
		local vgroup = em and em.component_name_to_contexts and em.component_name_to_contexts.vehicle
		local masters = type(vgroup) == "table" and vgroup.master or {}

		for vunit, vctx in pairs(masters) do
			if Unit.alive(vunit) and type(vctx) == "table" then
				apply_driver_boost(vunit, vctx, active_drivers[vunit] == true)
			end
		end
	end

	-- 出生回调（由 better_loadout_menu.lua 在发完副武器/手雷后触发）
	function BP.on_unit_spawned(unit, perk_name, state, player)
		if not active() or not unit or not Unit.alive(unit) then
			return
		end

		-- 重型护甲：保底恢复原版冲刺速度
		if perk_name == "perk_heavy_armor" then
			restore_heavy_armor_speed(unit)
		end

		-- 有力的臂膀：原版 +50 基础上再额外 +50（总 +100 近战伤害）
		if perk_name == "perk_strong_arm" then
			pcall(EntityAux.queue_command_master, unit, "character", "strong_arm_melee_upgrade", 100)
		end

		-- 精准呼叫：保底复制有 CD 蓝战备
		if perk_name == "perk_precision_call_in" then
			local em = type(state) == "table" and state.entity_manager
			local inv_comp = em and em.components and em.components.inventory

			duplicate_blue_cd_stratagems(unit, state, inv_comp)
		end

		-- 装填大师：出生主/副武器直接满备弹；激光瞄准：立刻套用武器加成
		local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state_master(unit, "inventory")

		if type(inv) == "table" then
			local rm = (perk_name == "perk_reload_master")

			if inv.primary_weapon then
				apply_weapon_perk_mods(state, inv.primary_weapon, perk_name, rm, false)
			end

			if inv.sidearm_weapon then
				apply_weapon_perk_mods(state, inv.sidearm_weapon, perk_name, rm, false)
			end
		end
	end

	-- 绘制载具/机甲机枪机炮装填进度条（HUD 底部中上方）
	local function draw_reload_hud(state)
		local rl_show = nil

		for u, rl in pairs(BP.veh_reloads) do
			if u and Unit.alive(u) and rl and rl.remain > 0 then
				rl_show = rl

				break
			end
		end

		if not rl_show then
			return
		end

		pcall(function()
			local hud = state.hud
			local gui = hud and (hud.gui or hud.hd_gui)

			if type(gui) ~= "table" or type(gui.rect) ~= "function" then
				return
			end

			local pct = math.max(0, math.min(1, 1 - rl_show.remain / rl_show.total))
			local bw, bh = 260, 26
			local bx, by = 640 - bw / 2, 130

			gui:rect(Vector3(bx - 2, by - 2, 950), Vector2(bw + 4, bh + 4), Color(200, 15, 18, 22))
			gui:rect(Vector3(bx, by, 951), Vector2(bw * pct, bh), Color(235, 240, 195, 55))

			local label = string.format("%s武器装填 %.1fs", rl_show.is_exo and "机甲" or "载具", rl_show.remain)

			if type(gui.text) == "function" then
				local prev = gui.current_font

				if type(gui.fonts) == "table" and gui.fonts.chat then
					gui:set_current_font("chat")
				end

				gui:text(label, Vector3(bx + 36, by + 6, 955), Color(255, 255, 255, 255))

				if prev and gui.current_font ~= prev then
					gui:set_current_font(prev)
				end
			end
		end)
	end

	-- ----------------------------------------------------------------------
	-- 主循环接入 WorldManager.update
	-- ----------------------------------------------------------------------
	local function tick(dt)
		hook_heavy_armor_and_melee()
		hook_precision_call_in()
		hook_rm_stratagem_drops()

		if not active() then
			return
		end

		local st = game_state()

		if not st or st.provinggrounds_seed then
			return
		end

		local d = (type(dt) == "number" and dt > 0 and dt < 0.5) and dt or (1 / 60)

		update_laser_priority_targets(st, d)
		update_vehicles_and_reloads(st, d)
		draw_reload_hud(st)
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_hb_better_perks") then
		local orig = wm.update

		wm.update = function(self, dt, ...)
			local ok, err = pcall(tick, dt)

			if not ok then
				log("tick err: " .. tostring(err))
			end

			return orig(self, dt, ...)
		end
		wm._hb_better_perks = true
	end
end
