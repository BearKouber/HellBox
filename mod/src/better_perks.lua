-- [better perks] 「更好的战略配备」10 项天赋机制（4 原版增强 + 6 全新天赋）。
-- 由 build.py 追加到 character_state_machine 末尾，位于 better_loadout_menu.lua 之后、better_gear.lua 之前。
--
-- 包含：
--   1. perk_lasersight        激光瞄准模块：保留激光线 + 激光瞄准单位绿色战备优先攻击 + 仅对直射武器生效（护甲结算后最终暴击伤害：战备武器+30%、主/副武器+10%，射程+50%）；对三叉戟不生效
--   2. perk_heavy_armor       重型护甲：保留重甲护甲 + 冲刺移速仅减速8% + 免疫击倒 + 受到伤害减免20%
--   3. perk_strong_arm        有力的臂膀：保留远投 + 近战伤害+50 + 受击判定增至2个目标（最多一次打两个）
--   4. perk_precision_call_in 精准呼叫：呼叫时间降低50% + 有冷却的蓝色战备选1个局内给2个且各自独立计算冷却，但被复制战备的冷却时间延长至125%
--   5. perk_reload_master     装填大师（新）：出生与自己呼叫的战备武器落地直接满备弹；背负补给包时可为所有机甲双臂武器（独立计费、优先补弹药比例最少的一臂，每臂消耗1格补给）及载具机枪/机炮/HAV主炮补弹
--   6. perk_driver_license    机动车驾驶证（新）：所有载具/机甲战备使用次数×2（如1辆→2辆；原版0冷却载具同步补加防连拍冷却：机甲/装甲车180s、摩托车90s）；驾驶载具/机甲时，启动与停止加速度+100%，所有载具移动速度+50%，且所驾驶载具/机甲受到伤害减免20%
--   7. perk_mysterious        静默协议（新）：脱战8s进入烟雾级隐身，踏入烟雾手雷/烟雾弹幕生效烟雾区立即进入隐身（每团烟雾限触发1次）；距敌军身体/车体碰撞边缘2米内持续3s才被发现；仅开枪/丢出战备球/扶人/受击/乘载具破隐（消音「忍者」改为5s内造成伤害超过3s破隐）；破隐前1.5s武器伤害+100%；HUD战备栏旁显示同款CD小贴图
--   8. perk_fortress_core     阵地核心（新）：所有有限次数的绿色防御战备使用次数×2（冷却时间正常）；位于自己已部署绿色战备或进行中的守卫/升旗/保护火箭/保护有血量阵地任务目标（不含人质护送）30m内时，自身伤害/防御/移速+5%，对应绿色防御塔伤害/防御/范围+25%（A/RX-34轨道炮炮台额外获得反重甲，非防御塔绿战备仅伤害+25%）；不在30m内则自身伤害/防御/移速-10%，30m外己方防御塔保持原本属性不削减
--   9. perk_scavenger         拾荒者（新）：常规地图初始全属性（伤害/血量/防御/战备冷却效率/移速）85%起手，每拾取1个样本+3%伤害/血量/防御/冷却效率与+1.5%移速（全部无上限，并自动回复1格弹药与1颗手雷）；无样本地图（报复打击/首领战/无样本自定义图）固定全属性110%与105%移速
--  10. perk_orbital_authority 轨道火力权限（新）：所有红色进攻战备伤害+25%、爆炸半径+15%
do
	local BP = BetterPerks or {}

	BetterPerks = BP

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "better_perks", tostring(msg))
		end
	end

	-- 门控：由官方修正参数「更好的战备平衡」（better_gear_balance -> HellBoxRoomGate）统一控制，与纯分槽彻底解耦
	local function active()
		local bl = rawget(_G, "BetterLoadout")

		if type(bl) == "table" and type(bl.is_balance_game) == "function" then
			return bl.is_balance_game() == true
		end

		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) == "table" and type(cm.param_on) == "function" then
			local ok, on = pcall(cm.param_on, "better_gear_balance")

			if ok and on == true then
				return true
			end
		end

		return type(bl) == "table" and type(bl.is_active_game) == "function" and bl.is_active_game() == true
	end

	BP.is_active = active

	-- 回放期只读表现门控：录像开启了「更好的战备平衡」时仅用于状态栏小贴图与纯视觉还原，绝不介入伤害/移速/刷怪逻辑
	local function replay_visual_active()
		local np = rawget(_G, "HellBoxNetPlayState")

		if type(np) ~= "table" or np.active ~= true then
			return false
		end

		local bl = rawget(_G, "BetterLoadout")

		if type(bl) == "table" and type(bl.is_balance_replay) == "function" then
			return bl.is_balance_replay() == true
		end

		return np.replay_bal == true
	end

	BP.is_replay_visual_active = replay_visual_active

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

	BP._go_avatar = function(go)
		return go and go:exists() and go:has("avatar_unit") and go:get("avatar_unit") or nil
	end
	BP._go_index = function(go)
		return go and go:exists() and go:has("index") and go:get("index") or nil
	end
	BP._go_owner = function(go)
		return go and go:owner() or nil
	end
	BP._go_samples = function(go)
		if go and go:exists() and go:has("research_samples") then
			return go:get("research_samples")
		end
		return nil
	end

	local function unit_path_of(unit)
		if not unit or not Unit.alive(unit) then
			return ""
		end

		local ok1, sp = pcall(Unit.get_data, unit, "settings_path")

		if ok1 and type(sp) == "string" and sp ~= "" then
			return sp
		end

		local lsm = rawget(_G, "LuaSettingsManager")
		local ok2, s = false, nil
		if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
			ok2, s = pcall(lsm.get_settings_by_unit, lsm, unit)
		end

		if ok2 and type(s) == "table" then
			local p = s.unit_path or s.settings_path or s.name

			if type(p) == "string" and p ~= "" then
				return p
			end
		end

		return ""
	end

	-- ----------------------------------------------------------------------
	-- 1. 武器实例级参数修正（激光瞄准模块：仅直射武器，射程+50%，暴击增伤+10%/+30%改为护甲结算后乘算；装填大师：落地满备弹；拾荒者：换弹速度随样本缩放）
	-- ----------------------------------------------------------------------
	local patched_weapons = setmetatable({}, { __mode = "k" }) -- unit -> { base_settings, base_wi, base_state_rd, perk_key, rm_full_done }
	BP.support_weapon_units = BP.support_weapon_units or setmetatable({}, { __mode = "k" }) -- wunit -> bool

	local function get_weapon_comp(state, wunit)
		for _, cname in ipairs({ "firearm", "launcher", "beamweapon", "flameweapon", "arcweapon" }) do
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

	local function is_trident_unit(wunit)
		return wunit ~= nil and Unit.alive(wunit) and unit_path_of(wunit):find("wep_lasershotgun") ~= nil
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
			local lsm = rawget(_G, "LuaSettingsManager")
			local ok, s = false, nil
			if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
				ok, s = pcall(lsm.get_settings_by_unit, lsm, wunit)
			end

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

	local function apply_weapon_perk_mods(state, wunit, perk_name, do_rm_full, is_support, owner_unit)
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
			-- 若自定义修正（体型缩放）先于天赋层写入了缩放后的 weapon_info/range，必须回退读取其未缩放原值，避免双重缩放（如 0.4*0.4=0.16）
			local cm = rawget(_G, "CustomModifiersMod")
			local cm_wsc = type(cm) == "table" and type(cm.wsc) == "table" and cm.wsc or nil
			local m_wrec = cm_wsc and cm_wsc[ctx.state] or nil
			local s_wrec = cm_wsc and sctx and type(sctx.state) == "table" and cm_wsc[sctx.state] or nil
			local base_wi = (type(cur_wi._hb_wsc_base) == "table" and cur_wi._hb_wsc_base)
				or (s_wrec and type(s_wrec.weapon_info) == "table" and type(s_wrec.weapon_info.base) == "table" and s_wrec.weapon_info.base)
				or (m_wrec and type(m_wrec.weapon_info) == "table" and type(m_wrec.weapon_info.base) == "table" and m_wrec.weapon_info.base)
				or cur_wi
			local base_range = (s_wrec and type(s_wrec.range) == "table" and type(s_wrec.range.base) == "number" and s_wrec.range.base)
				or (sctx and type(sctx.state) == "table" and sctx.state.range)
				or base_wi.range
			local base_min_range = (s_wrec and type(s_wrec.min_range_from_owner) == "table" and type(s_wrec.min_range_from_owner.base) == "number" and s_wrec.min_range_from_owner.base)
				or (sctx and type(sctx.state) == "table" and sctx.state.min_range_from_owner)
				or base_wi.min_range_from_owner
			local base_max_range = (s_wrec and type(s_wrec.max_range_from_owner) == "table" and type(s_wrec.max_range_from_owner.base) == "number" and s_wrec.max_range_from_owner.base)
				or (sctx and type(sctx.state) == "table" and sctx.state.max_range_from_owner)
				or base_wi.max_range_from_owner

			rec = {
				base_settings = ctx.settings,
				base_wi = base_wi,
				base_range = base_range,
				base_min_range = base_min_range,
				base_max_range = base_max_range,
				base_state_rd = tonumber(ctx.state.reload_duration),
				perk_key = nil,
				rm_full_done = false,
			}
			patched_weapons[wunit] = rec
		end

		BP.support_weapon_units[wunit] = (is_support == true)

		local scav_rel = nil

		if perk_name == "perk_scavenger" and type(BP.get_scavenger_reload_mult) == "function" then
			local m = BP.get_scavenger_reload_mult(owner_unit, state)

			if type(m) == "number" and m > 0.1 then
				scav_rel = m
			end
		end

		local want_rm = do_rm_full == true and not rec.rm_full_done
		local perk_key = tostring(perk_name or "") .. "|" .. (is_support and "sup" or "std")
			.. (scav_rel and ("|sr=" .. string.format("%.4f", scav_rel)) or "")

		if rec.perk_key == perk_key and not want_rm then
			return
		end

		-- 激光瞄准模块仅对直射武器（firearm / beamweapon）生效，抛物线/喷射/电弧类武器与三叉戟不生效
		-- 暴击伤害加成（主/副+10%、战备+30%）统一在 HealthComponent 护甲减免结算后乘算，不修改面板 power_crit，严守护甲等级阈值
		local is_trident = is_trident_unit(wunit)
		local is_laser = (perk_name == "perk_lasersight") and is_direct_fire_comp(cname) and not is_trident
		local wi = shallow_copy(rec.base_wi)

		if is_laser then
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

		-- 拾荒者换弹速度（与伤害/血量/防御/冷却同比例：初始 85% + 3%/样本，无样本图 110%；速度倍率 = 换弹耗时 / 倍率）
		if scav_rel then
			if type(wi.reload_duration) == "number" and wi.reload_duration > 0 then
				wi.reload_duration = math.max(0.1, wi.reload_duration / scav_rel)
			end

			if type(wi.reload_duration_fast) == "number" and wi.reload_duration_fast > 0 then
				wi.reload_duration_fast = math.max(0.1, wi.reload_duration_fast / scav_rel)
			end

			if type(wi.reload_duration_assisted) == "number" and wi.reload_duration_assisted > 0 then
				wi.reload_duration_assisted = math.max(0.1, wi.reload_duration_assisted / scav_rel)
			end
		end

		if type(rec.base_settings) == "table" then
			local ns = shallow_copy(rec.base_settings)

			ns.weapon_info = wi
			ctx.settings = ns
		end

		ctx.state.weapon_info = wi

		-- BeamweaponComponent 换弹直接读 ctx.state.reload_duration；仅在未处于换弹中时同步，避免干扰进度条
		local in_reload = (ctx.state.is_reloading == true) or ((tonumber(ctx.state.reload_time) or -1) > 0)

		if not in_reload then
			if scav_rel then
				local base_rd = (type(rec.base_state_rd) == "number" and rec.base_state_rd > 0 and rec.base_state_rd)
					or (type(rec.base_wi.reload_duration) == "number" and rec.base_wi.reload_duration > 0 and rec.base_wi.reload_duration)
					or nil

				if base_rd then
					ctx.state.reload_duration = math.max(0.1, base_rd / scav_rel)
				end
			elseif type(rec.base_state_rd) == "number" then
				ctx.state.reload_duration = rec.base_state_rd
			end
		end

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

	local function _go_owned_avatar_inner(go)
		return go and go:exists() and go:owned() and go:has("avatar_unit") and go:get("avatar_unit")
	end

	local function _go_any_avatar_inner(go)
		return go and go:exists() and go:has("avatar_unit") and go:get("avatar_unit")
	end

	local function _go_index_inner(go)
		return go and go:has("index") and go:get("index")
	end

	BP._owned_avatar = function(go)
		if not go then return nil end
		local ok, u = pcall(_go_owned_avatar_inner, go)
		return ok and u or nil
	end

	BP._any_avatar = function(go)
		if not go then return nil end
		local ok, u = pcall(_go_any_avatar_inner, go)
		return ok and u or nil
	end

	BP._go_index = function(go)
		if not go then return nil end
		local ok, idx = pcall(_go_index_inner, go)
		return ok and idx or nil
	end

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
				local unit = BP._owned_avatar(p.player_go)

				if unit and Unit.alive(unit) and EntityAux.has_component(unit, "character")
						and get_perk(unit, state) == "perk_lasersight" then
					local cst = EntityAux.state_master(unit, "character")

					if type(cst) == "table" and cst.is_aiming and not cst.is_seated then
						-- 仅持有直射武器且非三叉戟时延长可见激光红线长度（+50%）并触发绿战备优先索敌
						local s_inv = EntityAux.has_component(unit, "inventory") and EntityAux.state(unit, "inventory")
						local cur_w = cst.current_weapon or (type(s_inv) == "table" and s_inv.current_weapon) or nil
						local cur_trident = is_trident_unit(cur_w)

						if type(s_inv) == "table" and type(s_inv.perk_context) == "table" then
							local cur_cname = (cur_w and Unit.alive(cur_w)) and select(1, get_weapon_comp(state, cur_w)) or nil

							s_inv.perk_context.range_multiplier = (is_direct_fire_comp(cur_cname) and not cur_trident) and 1.5 or 1.0
						end

						if cur_trident then
							laser_marked[unit] = nil
						else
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
		end

		-- 若有有效激光标记目标，让射程内的我方绿色炮台优先锁定（没有标记时不建表，直接返回）
		if next(laser_marked) == nil then
			return
		end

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
							local lsm = rawget(_G, "LuaSettingsManager")
							local ok_s, es = false, nil
							if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
								ok_s, es = pcall(lsm.get_settings_by_unit, lsm, enemy_u)
							end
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
	-- 2. 重型护甲：冲刺移速仅减速 8%（x0.92）+ 免疫击倒 + 受到伤害减免 20%
	-- ----------------------------------------------------------------------
	local HEAVY_ARMOR_SPRINT_MULT = 0.92
	BP.heavy_armor_units = BP.heavy_armor_units or setmetatable({}, { __mode = "k" })

	local function apply_heavy_armor_speed(unit, mod_on)
		if not unit or not Unit.alive(unit) then
			return
		end

		pcall(function()
			local settings = LuaSettingsManager:get_settings_by_unit(unit)
			local ci = type(settings) == "table" and settings.character_info or nil

			if type(ci) ~= "table" then
				return
			end

			if mod_on ~= false then
				local max_sprint = tonumber(ci.move_speed_sprint_max)

				if max_sprint and max_sprint > 0 then
					EntityAux.queue_command_master(unit, "character", "move_speed_sprint_max", max_sprint * HEAVY_ARMOR_SPRINT_MULT)
					BP.heavy_armor_units[unit] = true
				end
			else
				local min_sprint = tonumber(ci.move_speed_sprint_min) or tonumber(ci.move_speed_sprint_max)

				if min_sprint and min_sprint > 0 then
					EntityAux.queue_command_master(unit, "character", "move_speed_sprint_max", min_sprint)
				end

				BP.heavy_armor_units[unit] = nil
			end
		end)
	end

	local function restore_heavy_armor_speed(unit)
		apply_heavy_armor_speed(unit, true)
	end

	local function hook_heavy_armor_and_melee()
		local ps = rawget(_G, "PerkSettings")

		-- 1C) 激光瞄准模块：对三叉戟完全不生效（隐藏三叉戟上的红线与挂件，切回其他武器自动恢复）
		if type(ps) == "table" and type(ps.perk_lasersight) == "table"
				and type(ps.perk_lasersight.update_slave) == "function"
				and not rawget(ps.perk_lasersight, "_hb_bp_notrident") then
			local orig_ls = ps.perk_lasersight.update_slave

			ps.perk_lasersight.update_slave = function(unit, inv_comp, pctx, dt, ...)
				if (active() or replay_visual_active()) and unit and Unit.alive(unit) and type(pctx) == "table" then
					local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state(unit, "inventory")
					local cw = type(inv) == "table" and inv.current_weapon or nil

					if is_trident_unit(cw) then
						local world = inv_comp and inv_comp.world_proxy and inv_comp.world_proxy:get_world()

						if pctx.is_enabled then
							pctx.is_enabled = false

							if world and pctx.laser_sight_particle then
								pcall(World.destroy_particles, world, pctx.laser_sight_particle)
								pctx.laser_sight_particle = nil
							end

							if pctx.laser_sight_unit and Unit.alive(pctx.laser_sight_unit) then
								pcall(Unit.flow_event, pctx.laser_sight_unit, "on_deactivated")
							end
						end

						if pctx.laser_sight_unit and Unit.alive(pctx.laser_sight_unit) then
							pcall(Unit.set_unit_visibility, pctx.laser_sight_unit, false)
						end

						pctx.was_aiming = false
						pctx._hb_trident_hidden = true

						return
					elseif pctx._hb_trident_hidden then
						pctx._hb_trident_hidden = nil
						pctx.old_current_weapon = nil

						if pctx.laser_sight_unit and Unit.alive(pctx.laser_sight_unit) and not pctx.is_hidden then
							pcall(Unit.set_unit_visibility, pctx.laser_sight_unit, true)
						end
					end
				end

				return orig_ls(unit, inv_comp, pctx, dt, ...)
			end
			ps.perk_lasersight._hb_bp_notrident = true
		end

		-- 2A) 移除重型护甲减速（覆写 PerkSettings.perk_heavy_armor.setup_master）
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

		-- 2C) 统一伤害与防御倍率结算：
		--   - 攻击端（BP._dmg_mult_target / BP._dmg_mult_val）：静默协议破隐1.5s ×2、阵地核心 ±25%、拾荒者 70%+5%/样本、轨道火力权限 红战备+25%
		--   - 防御端（BP.get_incoming_defense_mult）：重型护甲 ×0.75、阵地核心潜兵/防御塔 30m内 ×0.75 / 30m外 ×1.25
		-- 在 HealthComponent.calculate_damage 计算完护甲减免后统一结算，同时在 request_do_damage 中仅于 dm > 1 时放大远端友伤额度
		local hc = rawget(_G, "HealthComponent")

		if type(hc) == "table" and type(hc.calculate_damage) == "function" and not rawget(hc, "_hb_bp_calc_dmg") then
			local orig_calc = hc.calculate_damage

			hc.calculate_damage = function(unit, power, armorignore, armorpiercing, angle_inc, angle_hit, dt, ignore_armor, is_crit, ...)
				local dmg, zone, penetrated = orig_calc(unit, power, armorignore, armorpiercing, angle_inc, angle_hit, dt, ignore_armor, is_crit, ...)

				if active() and type(dmg) == "number" and dmg > 0 then
					if BP._ninja_hit_target and BP._ninja_hit_target == unit then
						local ninja_own = BP._ninja_hit_owner

						BP._ninja_hit_target = nil
						BP._ninja_hit_owner = nil

						if ninja_own and type(BP.record_ninja_stealth_damage) == "function" then
							BP.record_ninja_stealth_damage(ninja_own)
						end
					end

					if BP._dmg_mult_target and BP._dmg_mult_target == unit then
						local om = tonumber(BP._dmg_mult_val) or 1.0

						BP._dmg_mult_target = nil
						BP._dmg_mult_val = nil

						if om ~= 1.0 then
							dmg = dmg * om
						end
					end

					if unit and Unit.alive(unit) and type(BP.get_incoming_defense_mult) == "function" then
						local dm = BP.get_incoming_defense_mult(unit)

						if type(dm) == "number" and dm ~= 1.0 then
							dmg = dmg * dm
						end
					end
				end

				return dmg, zone, penetrated
			end
			hc._hb_bp_calc_dmg = true
		end

		if type(hc) == "table" and type(hc.command_master) == "function" and not rawget(hc, "_hb_bp_dmg") then
			BP._bp_dmg_pre = function(self, unit, ctx, command_name, data)
				if type(data) == "table" and unit and Unit.alive(unit) and EntityAux.owned(unit)
						and type(data.damage_hitpoints) == "number"
						and type(BP.get_incoming_defense_mult) == "function" then
					local dm = BP.get_incoming_defense_mult(unit)
					if type(dm) == "number" and dm > 1.0 then
						data = shallow_copy(data)
						data.damage_hitpoints = data.damage_hitpoints * dm
						return "data", data
					end
				end
				return nil
			end
			local bus = rawget(_G, "HellBoxBus")
			if type(bus) == "table" and type(bus.on_health_cmd) == "function" then
				bus.on_health_cmd("better_perks_def", {
					order = 400,
					cmds = { request_do_damage = true },
					active = active,
					pre = BP._bp_dmg_pre,
				}, hc)
			else
				local orig_cmd = hc.command_master
				hc.command_master = function(self, unit, ctx, command_name, data, a6)
					if active() and command_name == "request_do_damage" then
						local act, nd = BP._bp_dmg_pre(self, unit, ctx, command_name, data)
						if act == "data" then data = nd end
					end
					return orig_cmd(self, unit, ctx, command_name, data, a6)
				end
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

				local cst = nil
				local prev_cst_emp = nil
				local patched_cst_emp = false

				if EntityAux.has_component(wielder, "character") then
					cst = EntityAux.state(wielder, "character")

					if type(cst) == "table" then
						local cur_emp = tonumber(cst.extra_melee_power) or 0
						st.extra_melee_power = math.max(cur_emp, 100)
						-- 远端客机在房主侧的从端 character.extra_melee_power 默认为 0（strong_arm_melee_upgrade 仅本机生效）；
						-- 临时补齐至 100 再调原版 orig_ov，保证太刀等走 orig_ov 的近战在房主预测端同样按 +100 计算，调用后立即还原零残留
						if cur_emp < 100 then
							prev_cst_emp = cst.extra_melee_power
							cst.extra_melee_power = 100
							patched_cst_emp = true
						end
					end
				end

				local is_saber = (m_unit and Unit.alive(m_unit) and unit_path_of(m_unit):find("wep_saber") ~= nil)
					or (type(m_ctx) == "table" and type(m_ctx.settings) == "table"
						and type(m_ctx.settings.weapon_info) == "table"
						and type(m_ctx.settings.weapon_info.attributes) == "table"
						and m_ctx.settings.weapon_info.attributes.sword == true)

				if type(minfo) ~= "table" or minfo.hit_all or is_saber then
					local ok, r1, r2, r3 = pcall(orig_ov, self, ctx_pair, actors)
					if patched_cst_emp and type(cst) == "table" then
						cst.extra_melee_power = prev_cst_emp
					end
					if not ok then
						error(r1, 0)
					end
					return r1, r2, r3
				end

				if patched_cst_emp and type(cst) == "table" then
					cst.extra_melee_power = prev_cst_emp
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
	-- 4. 精准呼叫：呼叫时间降低 50%；有 CD 的蓝色战备选 1 个局内给 2 个且独立算 CD，但被复制战备的 CD 延长至 125%
	-- ----------------------------------------------------------------------
	local function make_prec_cd_info(def)
		if type(def) ~= "table" or type(def.cooldown_time) ~= "number" or def.cooldown_time <= 0 then
			return def
		end

		if def._hb_prec_cd125 then
			return def
		end

		local copy = shallow_copy(def)

		copy.cooldown_time = def.cooldown_time * 1.25
		copy._hb_prec_cd125 = true

		return copy
	end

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
		local duped_ids = {}

		for _, s in ipairs(inv.stratagems) do
			new_list[#new_list + 1] = s

			if type(s) == "table" and s.id ~= nil then
				local def = s.loadout_info

				if type(def) ~= "table" and type(LoadoutSettings) == "table" and type(LoadoutSettings.stratagems) == "table" then
					def = LoadoutSettings.stratagems[s.id]
				end

				if type(def) == "table" and def.stratagem_type == "supply" and (tonumber(def.cooldown_time) or 0) > 0 then
					-- 受精准呼叫复制翻倍的战备：原槽与副槽均标记为 125% CD，并同步调整 loadout_info.cooldown_time 使 HUD 进度条一致
					local cd125_info = make_prec_cd_info(def)

					s.loadout_info = cd125_info
					s._hb_prec_cd_mult = 1.25
					duped_ids[s.id] = true

					local dup = {
						id = s.id,
						cooldown_timer = 0,
						uses_left = s.uses_left,
						upgrade_value = s.upgrade_value or 0,
						loadout_info = cd125_info,
						_hb_prec_cd_mult = 1.25,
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
		inv._hb_prec_duped_ids = duped_ids

		if added > 0 then
			inv.stratagems = new_list
			inv.dirty = true

			-- 同步本机 slave 槽位（确保 HUD 立即完整渲染两个独立图标与 125% 倒计时）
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

			log("precision_call_in: duplicated " .. tostring(added) .. " blue cooldown stratagem(s) with 125% cooldown")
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
						elseif pk == "perk_fortress_core" and type(BP.apply_fortress_unlimited_turrets) == "function" then
							BP.apply_fortress_unlimited_turrets(unit, gs, self)
						elseif pk == "perk_driver_license" and type(BP.apply_driver_vehicle_2x) == "function" then
							BP.apply_driver_vehicle_2x(unit, gs, self)
						elseif pk == "perk_scavenger" and type(BP.apply_scavenger_cd) == "function" then
							BP.scav_active_units[unit] = true
							BP.apply_scavenger_cd(unit, gs)
							if type(BP.apply_scavenger_regen) == "function" then
								BP.apply_scavenger_regen(unit, gs)
							end
						end
					end)
				end

				return unpack(res)
			end
			ic._hb_bp_prec_dup = true
		end

		-- 4C) 兜底校验 throw_stratagem：
		--     - 精准呼叫：确保受复制的蓝战备实际写入 125% 冷却并同步客机
		--     - 阵地核心：确保有限绿战备使用次数×2 且保持正常冷却时间
		--     - 机动车驾驶证：确保载具/机甲战备使用次数×2
		--     - 拾荒者：确保扔球前已套用当前样本数对应的战备冷却倍率
		if type(ic) == "table" and type(ic.command_master) == "function" and not rawget(ic, "_hb_bp_prec_cd") then
			local orig_cm = ic.command_master

			ic.command_master = function(self, unit, ctx, command_name, data, ...)
				local pre_zero = nil
				local pre_dl_uses = nil
				local is_fortress_throw = false
				local is_driver_throw = false
				local is_stratagems_sync = false
				local sync_pk = nil
				local inv = type(ctx) == "table" and ctx.state

				if active() and command_name == "stratagems" and type(data) == "table"
						and type(inv) == "table" and unit and Unit.alive(unit) then
					-- 复活继承 player.stratagems（或战备轮盘下发新战备）前清理旧槽位残留标记：
					-- 若 src 自带 _hb_fc_patched/_hb_dl_patched（死亡前保留的真实剩余次数与CD），原版 pairs(src) 会完整拷回不重复加倍；
					-- 若 src 是干净原版战备（无标记），清掉复用旧表残留标记让下方 apply_* 正确补倍。
					if type(inv.stratagems) == "table" then
						for i, src in ipairs(data) do
							local dst = inv.stratagems[i]

							if type(dst) == "table" and type(src) == "table" then
								if not src._hb_fc_patched then
									dst._hb_fc_patched = nil
									dst._hb_fc_orig_li = nil
									dst._hb_fc_orig_max = nil
									dst._hb_fc_bonus = nil
								end

								if not src._hb_dl_patched then
									dst._hb_dl_patched = nil
									dst._hb_dl_orig_li = nil
									dst._hb_dl_orig_max = nil
									dst._hb_dl_bonus = nil
								end
							end
						end
					end

					local gs_s = game_state()
					local pk_s = get_perk(unit, gs_s)

					if pk_s == "perk_fortress_core" or pk_s == "perk_driver_license" then
						is_stratagems_sync = true
						sync_pk = pk_s
					end
				elseif active() and command_name == "throw_stratagem" and not self.infinite_ammo
						and type(inv) == "table" and type(inv.stratagems) == "table"
						and unit and Unit.alive(unit) then
					local gs = game_state()
					local pk = get_perk(unit, gs)

					if pk == "perk_precision_call_in" then
						pre_zero = {}

						for i, entry in ipairs(inv.stratagems) do
							if type(entry) == "table" and entry.id == data and (tonumber(entry.cooldown_timer) or 0) <= 0 then
								pre_zero[i] = true
							end
						end
					elseif pk == "perk_fortress_core" then
						is_fortress_throw = true

						if type(BP.apply_fortress_unlimited_turrets) == "function" then
							pcall(BP.apply_fortress_unlimited_turrets, unit, gs, self)
						end
					elseif pk == "perk_driver_license" then
						is_driver_throw = true

						if type(BP.apply_driver_vehicle_2x) == "function" then
							pcall(BP.apply_driver_vehicle_2x, unit, gs, self)
						end

						pre_dl_uses = {}

						for i, entry in ipairs(inv.stratagems) do
							if type(entry) == "table" and entry.id == data and type(entry.loadout_info) == "table"
									and entry.loadout_info._hb_dl_2x == true then
								pre_dl_uses[i] = tonumber(entry.uses_left) or 0
							end
						end
					elseif pk == "perk_scavenger" then
						if type(BP.apply_scavenger_cd) == "function" then
							pcall(BP.apply_scavenger_cd, unit, gs)
						end
					end
				end

				local res = { orig_cm(self, unit, ctx, command_name, data, ...) }

				if is_stratagems_sync then
					-- 原版 command_master("stratagems") 会把 loadout_info 重置回原版（清掉 2x num_uses 与驾驶证防连拍冷却），
					-- 立即按当前天赋重建 loadout_info 并把真实剩余次数与冷却同步到 slave/HUD，且绝不重复叠加 uses_left。
					if sync_pk == "perk_fortress_core" and type(BP.apply_fortress_unlimited_turrets) == "function" then
						pcall(BP.apply_fortress_unlimited_turrets, unit, game_state(), self)
					elseif sync_pk == "perk_driver_license" and type(BP.apply_driver_vehicle_2x) == "function" then
						pcall(BP.apply_driver_vehicle_2x, unit, game_state(), self)
					end
				elseif is_fortress_throw and type(BP.apply_fortress_unlimited_turrets) == "function" then
					pcall(BP.apply_fortress_unlimited_turrets, unit, game_state(), self)
				elseif is_driver_throw then
					if type(BP.apply_driver_vehicle_2x) == "function" then
						pcall(BP.apply_driver_vehicle_2x, unit, game_state(), self)
					end

					-- 机动车驾驶证载具防连拍冷却：原版载具 LoadoutSettings.cooldown_time=0，
					-- 扔出第 1 辆后还有剩余次数且原版未写入冷却时，按槽位补加冷却（机甲/装甲车 180s、摩托 90s）× 全局冷却倍率并同步客机
					if pre_dl_uses and type(inv) == "table" and type(inv.stratagems) == "table" then
						pcall(function()
							local mult_global = tonumber(inv.stratagem_cooldown_multiplier) or 1
							local s_inv = EntityAux.state(unit, "inventory")
							local s_slots = (type(s_inv) == "table" and s_inv ~= inv) and s_inv.stratagems or nil

							for i, prev_u in pairs(pre_dl_uses) do
								local entry = inv.stratagems[i]

								if type(entry) == "table" then
									local cur_u = tonumber(entry.uses_left) or 0
									local cur_cd = tonumber(entry.cooldown_timer) or 0
									local slot_cd = type(entry.loadout_info) == "table" and tonumber(entry.loadout_info.cooldown_time) or 0

									if cur_u < prev_u and cur_u > 0 and cur_cd <= 0.05 and slot_cd > 0 then
										local want_cd = slot_cd * mult_global

										self:set_protected(entry, "cooldown_timer", want_cd)
										entry.last_sync = want_cd

										if type(s_slots) == "table" and type(s_slots[i]) == "table" then
											s_slots[i].cooldown_timer = want_cd
										end

										if type(self.trigger_rpc_event_to_others) == "function" then
											pcall(self.trigger_rpc_event_to_others, self, "rpc_stratagem_info", unit, i, entry.id, entry.upgrade_value or 0, want_cd)
										end
									end
								end
							end
						end)
					end
				end

				if pre_zero and type(inv) == "table" and type(inv.stratagems) == "table" then
					pcall(function()
						local mult_global = tonumber(inv.stratagem_cooldown_multiplier) or 1
						local dup_ids = type(inv._hb_prec_duped_ids) == "table" and inv._hb_prec_duped_ids or nil

						for i, entry in ipairs(inv.stratagems) do
							if pre_zero[i] and type(entry) == "table" and (tonumber(entry.cooldown_timer) or 0) > 0 then
								local is_duped = (entry._hb_prec_cd_mult ~= nil) or (dup_ids and dup_ids[entry.id] == true)

								if is_duped then
									local base_def = type(LoadoutSettings) == "table" and type(LoadoutSettings.stratagems) == "table"
										and LoadoutSettings.stratagems[entry.id]
									local base_cd = type(base_def) == "table" and tonumber(base_def.cooldown_time) or nil

									if base_cd and base_cd > 0 then
										local want_cd = base_cd * 1.25 * mult_global

										if entry.cooldown_timer < want_cd - 0.1 then
											self:set_protected(entry, "cooldown_timer", want_cd)
											entry.last_sync = want_cd

											if type(self.trigger_rpc_event_to_others) == "function" then
												pcall(self.trigger_rpc_event_to_others, self, "rpc_stratagem_info", unit, i, entry.id, entry.upgrade_value or 0, want_cd)
											end
										end
									end
								end
							end
						end
					end)
				end

				return unpack(res)
			end
			ic._hb_bp_prec_cd = true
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

	-- 判定非机甲载具武器是否为装填大师可补弹武器（机枪、机炮、HAV主炮）
	local function is_mg_or_autocannon_weapon(wunit)
		local wp = unit_path_of(wunit)

		if wp:find("mechsuit_01") or wp:find("mechsuit_03_flamethrower") or wp:find("mechsuit_03_cannon") then
			return true
		end

		if wp:find("autocannon") or wp:find("minigun") or wp:find("machinegun")
				or wp:find("infantryvehicle_main_turret") or wp:find("infantryvehicle_cannon_turret") then
			return true
		end

		return false
	end

	local function get_weapon_ammo_status(state, wunit)
		local cname, ctx = get_weapon_comp(state, wunit)
		local st = ctx and ctx.state

		if type(st) ~= "table" then
			return nil, nil, nil
		end

		local wi = st.weapon_info or (ctx.settings and ctx.settings.weapon_info)
		local cap = tonumber(st.magazine_capacity) or (type(wi) == "table" and tonumber(wi.magazine_capacity))
		local cur = tonumber(st.rounds) or tonumber(st.ammo)

		if cap and cap > 0 and cur then
			return cur, cap, cname
		end

		return nil, nil, nil
	end

	local function arm_label_of(wunit)
		local wp = unit_path_of(wunit)

		if wp:find("mechsuit_01") then
			return "机枪"
		elseif wp:find("mechsuit_02_autocannon_arm_right") then
			return "右机炮"
		elseif wp:find("mechsuit_02_autocannon_arm") then
			return "左机炮"
		elseif wp:find("mechsuit_03_cannon") then
			return "大炮"
		elseif wp:find("mechsuit_03_flamethrower") then
			return "喷火器"
		end

		return "武器"
	end

	-- 收集机甲双臂所有独立可补弹条目：{ kind="weapon"|"exo_missiles", unit=..., cur=..., cap=..., ratio=..., label=... }
	local function get_exosuit_arms(state, vunit)
		local arms = {}
		local seen = {}

		local function add_weapon_arm(wu)
			if wu and Unit.alive(wu) and not seen[wu] and EntityAux.owned(wu)
					and (EntityAux.has_component(wu, "firearm") or EntityAux.has_component(wu, "flameweapon")) then
				seen[wu] = true

				local cur, cap = get_weapon_ammo_status(state, wu)

				if cur and cap and cap > 0 then
					arms[#arms + 1] = {
						kind = "weapon",
						unit = wu,
						cur = cur,
						cap = cap,
						ratio = math.max(0, math.min(1, cur / cap)),
						label = arm_label_of(wu),
					}
				end
			end
		end

		-- 1) 机甲本体自带武器（EXO-44 转管机枪）
		add_weapon_arm(vunit)

		-- 2) EXO-44 导弹舱（exosuit_inventory.num_grenades，满弹 8 发）
		if EntityAux.owned(vunit) and EntityAux.has_component(vunit, "exosuit_inventory") then
			local est = EntityAux.state_master(vunit, "exosuit_inventory")

			if type(est) == "table" and type(est.num_grenades) == "number" then
				local cap = 8
				local cur = math.max(0, est.num_grenades)

				arms[#arms + 1] = {
					kind = "exo_missiles",
					unit = vunit,
					cur = cur,
					cap = cap,
					ratio = math.max(0, math.min(1, cur / cap)),
					label = "导弹",
				}
			end
		end

		-- 3) 双臂挂点武器（EXO-48 左右机炮、EXO-51 大炮与喷火器）
		local sst = EntityAux.has_component(vunit, "seat") and EntityAux.state(vunit, "seat")

		if type(sst) == "table" and type(sst.seat_weapon_units) == "table" then
			for _, wu in pairs(sst.seat_weapon_units) do
				if type(wu) == "table" then
					for _, sub in pairs(wu) do
						add_weapon_arm(sub)
					end
				else
					add_weapon_arm(wu)
				end
			end
		end

		return arms
	end

	-- 挑出机甲上弹药比例最少且未满弹的一臂（优先空弹，其次按剩余百分比升序）
	local function pick_lowest_exosuit_arm(state, vunit)
		local arms = get_exosuit_arms(state, vunit)
		local best = nil

		for _, a in ipairs(arms) do
			if a.cur < a.cap - 0.01 then
				if not best or a.ratio < best.ratio - 1e-4
						or (math.abs(a.ratio - best.ratio) <= 1e-4 and a.cur < best.cur) then
					best = a
				end
			end
		end

		return best
	end

	-- 收集非机甲载具上所有本机可由装填大师补弹的武器单位（APC/HAV/摩托/壁垒机枪机炮）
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

		add_if_valid(vunit)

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
		local cur, cap = get_weapon_ammo_status(state, wunit)

		return cur ~= nil and cap ~= nil and cur < cap - 0.01
	end

	local function refill_single_weapon(state, wu)
		if not wu or not Unit.alive(wu) or not EntityAux.owned(wu) then
			return
		end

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

	local function refill_exosuit_arm(state, arm)
		if type(arm) ~= "table" or not arm.unit or not Unit.alive(arm.unit) then
			return
		end

		if arm.kind == "exo_missiles" then
			pcall(EntityAux.queue_command_master, arm.unit, "exosuit_inventory", "set_full_ammo", nil)
		else
			refill_single_weapon(state, arm.unit)
		end
	end

	local function refill_vehicle_mg_autocannons(state, weapons)
		for _, wu in ipairs(weapons) do
			refill_single_weapon(state, wu)
		end
	end

	BP.veh_reloads = BP.veh_reloads or {}

	local function is_weapon_reload_locked(wunit)
		if not active() or not wunit then
			return false
		end

		for _, rl in pairs(BP.veh_reloads) do
			if type(rl) == "table" then
				if rl.is_exo then
					if type(rl.arm) == "table" and rl.arm.kind == "weapon" and rl.arm.unit == wunit then
						return true
					end
				elseif type(rl.locked_weapons) == "table" and rl.locked_weapons[wunit] then
					return true
				end
			end
		end

		return false
	end

	local function is_exo_missile_reload_locked(vunit)
		if not active() or not vunit then
			return false
		end

		for _, rl in pairs(BP.veh_reloads) do
			if type(rl) == "table" and rl.is_exo and rl.vehicle == vunit
					and type(rl.arm) == "table" and rl.arm.kind == "exo_missiles" then
				return true
			end
		end

		return false
	end

	local function force_stop_weapon_fire(state, wu, vunit)
		if not wu or not Unit.alive(wu) then
			return
		end

		local cname, wctx = get_weapon_comp(state, wu)

		if wctx and type(wctx.state) == "table" then
			wctx.state.firing_auto = false
			wctx.state.firing_single = false
			wctx.state.firing_auto_input = false

			if type(wctx.state.fire_timer) == "number" then
				wctx.state.fire_timer = math.max(wctx.state.fire_timer, 0.1)
			end
		end

		if cname and EntityAux.has_component(wu, cname) then
			local sst = EntityAux.state(wu, cname)

			if type(sst) == "table" then
				sst.firing_auto = false
				sst.firing_single = false

				if type(sst.fire_timer) == "number" then
					sst.fire_timer = math.max(sst.fire_timer, 0.1)
				end
			end

			pcall(EntityAux.queue_command_master, wu, cname, "firing_auto", false)
		end

		-- EXO-44 机枪挂在机甲本体上：清除 ExosuitStateDefault.is_firing 锁存，装完松手/按住都能顺畅恢复开火
		if vunit and wu == vunit and EntityAux.has_component(vunit, "vehicle") then
			local vst = EntityAux.state_master(vunit, "vehicle")

			if type(vst) == "table" then
				vst.is_firing = false
			end
		end
	end

	local function lock_weapon_state_tbl(st)
		if type(st) ~= "table" then
			return
		end

		st.firing_auto = false
		st.firing_single = false
		st.firing_auto_input = false

		if type(st.fire_timer) == "number" then
			st.fire_timer = math.max(st.fire_timer, 0.05)
		end
	end

	local function enforce_locked_weapon_contexts(contexts)
		if not active() or type(contexts) ~= "table" or not next(BP.veh_reloads) then
			return
		end

		for _, rl in pairs(BP.veh_reloads) do
			if type(rl) == "table" then
				if rl.is_exo then
					local arm = rl.arm

					if type(arm) == "table" and arm.kind == "weapon" and arm.unit then
						local ctx = contexts[arm.unit]

						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end
					end
				elseif type(rl.locked_weapons) == "table" then
					for wu in pairs(rl.locked_weapons) do
						local ctx = contexts[wu]

						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end
					end
				end
			end
		end
	end

	local function hook_vehicle_reload_fire_lock()
		-- 1) FirearmComponent：command_master / command_slave / update_masters / update_slaves 四层锁火，
		--    装填中的那一臂/对应炮塔彻底禁止开火（不耗弹、不出射线/特效、不发单发 RPC），另一臂与未换弹武器完全不受影响
		local fc = rawget(_G, "FirearmComponent")

		if type(fc) == "table" and not rawget(fc, "_hb_bp_rlock") then
			if type(fc.command_master) == "function" then
				local orig_fc = fc.command_master

				fc.command_master = function(self, unit, ctx, cmd, data, ...)
					if (cmd == "firing_auto" or cmd == "firing_single") and is_weapon_reload_locked(unit) then
						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end

						if unit and Unit.alive(unit) and EntityAux.has_component(unit, "firearm") then
							lock_weapon_state_tbl(EntityAux.state(unit, "firearm"))
						end

						return
					end

					return orig_fc(self, unit, ctx, cmd, data, ...)
				end
			end

			if type(fc.command_slave) == "function" then
				local orig_fcs = fc.command_slave

				fc.command_slave = function(self, unit, ctx, cmd, data, ...)
					if (cmd == "firing_auto" or cmd == "firing_single") and is_weapon_reload_locked(unit) then
						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end

						return
					end

					return orig_fcs(self, unit, ctx, cmd, data, ...)
				end
			end

			if type(fc.update_masters) == "function" then
				local orig_fum = fc.update_masters

				fc.update_masters = function(self, contexts, dt, ...)
					enforce_locked_weapon_contexts(contexts)

					return orig_fum(self, contexts, dt, ...)
				end
			end

			if type(fc.update_slaves) == "function" then
				local orig_fus = fc.update_slaves

				fc.update_slaves = function(self, contexts, dt, ...)
					enforce_locked_weapon_contexts(contexts)

					return orig_fus(self, contexts, dt, ...)
				end
			end

			fc._hb_bp_rlock = true
		end

		-- 2) FlameweaponComponent（EXO-51 喷火臂）：四层锁火，喷火换弹期间绝不喷火/耗燃料/生火区
		local flc = rawget(_G, "FlameweaponComponent")

		if type(flc) == "table" and not rawget(flc, "_hb_bp_rlock") then
			if type(flc.command_master) == "function" then
				local orig_flc = flc.command_master

				flc.command_master = function(self, unit, ctx, cmd, data, ...)
					if (cmd == "firing_auto" or cmd == "firing_single") and is_weapon_reload_locked(unit) then
						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end

						if unit and Unit.alive(unit) and EntityAux.has_component(unit, "flameweapon") then
							lock_weapon_state_tbl(EntityAux.state(unit, "flameweapon"))
						end

						return
					end

					return orig_flc(self, unit, ctx, cmd, data, ...)
				end
			end

			if type(flc.command_slave) == "function" then
				local orig_flcs = flc.command_slave

				flc.command_slave = function(self, unit, ctx, cmd, data, ...)
					if (cmd == "firing_auto" or cmd == "firing_single") and is_weapon_reload_locked(unit) then
						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end

						return
					end

					return orig_flcs(self, unit, ctx, cmd, data, ...)
				end
			end

			if type(flc.update_masters) == "function" then
				local orig_flum = flc.update_masters

				flc.update_masters = function(self, contexts, dt, ...)
					enforce_locked_weapon_contexts(contexts)

					return orig_flum(self, contexts, dt, ...)
				end
			end

			if type(flc.update_slaves) == "function" then
				local orig_flus = flc.update_slaves

				flc.update_slaves = function(self, contexts, dt, ...)
					enforce_locked_weapon_contexts(contexts)

					return orig_flus(self, contexts, dt, ...)
				end
			end

			flc._hb_bp_rlock = true
		end

		-- 3) LauncherComponent 兜底锁火
		local lc = rawget(_G, "LauncherComponent")

		if type(lc) == "table" and not rawget(lc, "_hb_bp_rlock") then
			if type(lc.command_master) == "function" then
				local orig_lc = lc.command_master

				lc.command_master = function(self, unit, ctx, cmd, data, ...)
					if (cmd == "firing_auto" or cmd == "firing_single") and is_weapon_reload_locked(unit) then
						if type(ctx) == "table" then
							lock_weapon_state_tbl(ctx.state)
						end

						return
					end

					return orig_lc(self, unit, ctx, cmd, data, ...)
				end
			end

			lc._hb_bp_rlock = true
		end

		-- 4) ExosuitInventoryComponent + ExosuitStateDefault（EXO-44 机枪/导弹输入层与命令层双保险）
		local eic = rawget(_G, "ExosuitInventoryComponent")

		if type(eic) == "table" and type(eic.command_master) == "function" and not rawget(eic, "_hb_bp_rlock") then
			local orig_eic = eic.command_master

			eic.command_master = function(self, unit, ctx, cmd, data, ...)
				if cmd == "launch_grenade" and is_exo_missile_reload_locked(unit) then
					return
				end

				return orig_eic(self, unit, ctx, cmd, data, ...)
			end
			eic._hb_bp_rlock = true
		end

		local esd = rawget(_G, "ExosuitStateDefault")

		if type(esd) == "table" and type(esd.update) == "function" and not rawget(esd, "_hb_bp_rlock") then
			local orig_esd = esd.update

			esd.update = function(unit, ctx, dt, ...)
				local vst = type(ctx) == "table" and ctx.state
				local inp = type(vst) == "table" and vst.input_data

				if active() and type(inp) == "table" then
					local lock_mg = is_weapon_reload_locked(unit)
					local lock_msl = is_exo_missile_reload_locked(unit)

					if lock_mg or lock_msl then
						local saved_fire = inp.fire
						local saved_throw = inp.throw

						if lock_mg then
							inp.fire = false
						end

						if lock_msl then
							inp.throw = false
							vst.grenade_cooldown_time = math.max(tonumber(vst.grenade_cooldown_time) or 0, 0.25)
						end

						local ok, r1, r2, r3 = pcall(orig_esd, unit, ctx, dt, ...)

						inp.fire = saved_fire
						inp.throw = saved_throw

						if not ok then
							error(r1)
						end

						return r1, r2, r3
					end
				end

				return orig_esd(unit, ctx, dt, ...)
			end
			esd._hb_bp_rlock = true
		end
	end

	BP._read_reload_pressed_body = function(player)
		local pad = type(player) == "table" and player.pad_number

		if pad == _G.KEYBOARD_MOUSE_PAD_NUMBER or pad == 0 then
			if rawget(_G, "Keyboard") and Keyboard.pressed then
				local r_idx = Keyboard.button_index and Keyboard.button_index("r")

				if r_idx and Keyboard.pressed(r_idx) then
					return true
				end
			end

			return false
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
	end

	local function read_reload_pressed(player)
		local ok, pressed = pcall(BP._read_reload_pressed_body, player)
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

	local WEAPON_PERK_SLOTS = { "primary_weapon", "sidearm_weapon", "support_weapon" }
	local wep_perk_scan_acc = 0.2

	local function update_vehicles_and_reloads(state, dt)
		local active_drivers = {} -- vunit -> true
		wep_perk_scan_acc = wep_perk_scan_acc + dt
		local do_wep_mods = wep_perk_scan_acc >= 0.2
		if do_wep_mods then
			wep_perk_scan_acc = 0
		end

		for _, p in pairs(state.players or {}) do
			local unit = BP._owned_avatar(p.player_go)

			if unit and Unit.alive(unit) and EntityAux.has_component(unit, "character") then
				local cst = EntityAux.state_master(unit, "character")
				local perk = get_perk(unit, state)
				-- 引擎真实字段名：cst.current_seat_unit
				local vunit = type(cst) == "table" and cst.current_seat_unit

				-- 实时维护手持武器天赋增益与重甲冲刺移速（0.2s 节流，避免每帧重复扫描 3 个武器槽）
				if do_wep_mods then
					if perk == "perk_heavy_armor" and not BP.heavy_armor_units[unit] then
						apply_heavy_armor_speed(unit, true)
					elseif perk ~= "perk_heavy_armor" and BP.heavy_armor_units[unit] then
						apply_heavy_armor_speed(unit, false)
					end

					local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state_master(unit, "inventory")

					if type(inv) == "table" then
						for i = 1, 3 do
							local slot = WEAPON_PERK_SLOTS[i]
							local wu = inv[slot]

							if wu and Unit.alive(wu) then
								-- 出生主/副武器满备弹；自己呼叫的支援武器已在 WeaponPickupComponent 落地时自动满备弹
								local is_rm_spawn = (perk == "perk_reload_master") and (slot ~= "support_weapon")

								apply_weapon_perk_mods(state, wu, perk, is_rm_spawn, slot == "support_weapon", unit)
							end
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

					-- 装填大师：在机甲中全武器两臂独立按剩余比例最少补弹（每臂消耗1格补给）；普通载具按原逻辑补机枪/机炮/HAV主炮
					if perk == "perk_reload_master" then
						local rl = BP.veh_reloads[unit]
						local exo = is_exosuit_vehicle(vunit)
						local bp = find_ammo_backpack(unit)

						if rl and rl.vehicle == vunit then
							local arm_ok = (not rl.is_exo) or (type(rl.arm) == "table" and rl.arm.unit and Unit.alive(rl.arm.unit))
							local weapons = {}

							if not rl.is_exo then
								for _, wu in ipairs(rl.weapons or get_vehicle_mg_autocannons(vunit)) do
									if wu and Unit.alive(wu) and EntityAux.owned(wu) then
										weapons[#weapons + 1] = wu
									end
								end
							end

							if not bp or not arm_ok or (not rl.is_exo and #weapons == 0) then
								BP.veh_reloads[unit] = nil
							else
								rl.remain = rl.remain - dt

								-- 装填期间彻底禁火正在换弹的那一臂/对应炮塔（另一臂与满弹未换弹炮塔仍可正常射击）
								if rl.is_exo and rl.arm then
									if rl.arm.kind == "exo_missiles" then
										local vst = EntityAux.has_component(vunit, "vehicle") and EntityAux.state_master(vunit, "vehicle")

										if type(vst) == "table" then
											vst.grenade_cooldown_time = math.max(tonumber(vst.grenade_cooldown_time) or 0, 0.25)
										end
									elseif rl.arm.unit and Unit.alive(rl.arm.unit) then
										force_stop_weapon_fire(state, rl.arm.unit, vunit)
									end
								else
									local locked = {}

									for _, wu in ipairs(weapons) do
										locked[wu] = true
										force_stop_weapon_fire(state, wu, vunit)
									end

									rl.weapons = weapons
									rl.locked_weapons = locked
								end

								if rl.remain <= 0 then
									-- 使用引擎原生 backpack_used 命令，同步扣减 num_uses / float_num_uses 与外观可见性
									pcall(EntityAux.queue_command_master, bp, "ammo_backpack", "backpack_used", 1)

									if rl.is_exo and rl.arm then
										refill_exosuit_arm(state, rl.arm)
										log("reload_master: refilled exosuit arm [" .. tostring(rl.arm.label) .. "], consumed 1 supply pack")
									else
										refill_vehicle_mg_autocannons(state, weapons)
										log("reload_master: refilled vehicle MG/autocannon ammo, consumed 1 supply pack")
									end

									BP.veh_reloads[unit] = nil
								end
							end
						elseif bp and read_reload_pressed(p) then
							if exo then
								local best_arm = pick_lowest_exosuit_arm(state, vunit)

								if best_arm then
									BP.veh_reloads[unit] = {
										vehicle = vunit,
										remain = 8.0,
										total = 8.0,
										is_exo = true,
										arm = best_arm,
										label = best_arm.label,
									}

									if best_arm.kind == "exo_missiles" then
										local vst = EntityAux.has_component(vunit, "vehicle") and EntityAux.state_master(vunit, "vehicle")

										if type(vst) == "table" then
											vst.grenade_cooldown_time = math.max(tonumber(vst.grenade_cooldown_time) or 0, 0.25)
										end
									else
										force_stop_weapon_fire(state, best_arm.unit, vunit)
									end

									log("reload_master: started 8.0s exosuit reload for arm [" .. tostring(best_arm.label) .. "]")
								end
							else
								local all_weapons = get_vehicle_mg_autocannons(vunit)
								local need_weapons = {}

								for _, wu in ipairs(all_weapons) do
									if weapon_needs_ammo(state, wu) then
										need_weapons[#need_weapons + 1] = wu
									end
								end

								if #need_weapons > 0 then
									local locked = {}

									for _, wu in ipairs(need_weapons) do
										locked[wu] = true
										force_stop_weapon_fire(state, wu, vunit)
									end

									BP.veh_reloads[unit] = {
										vehicle = vunit,
										remain = 10.0,
										total = 10.0,
										is_exo = false,
										weapons = need_weapons,
										locked_weapons = locked,
										label = "武器",
									}
									log("reload_master: started 10.0s vehicle MG/autocannon reload (" .. tostring(#need_weapons) .. " weapons)")
								end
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

		-- 精准呼叫：保底复制有 CD 蓝战备；阵地核心：保底有限绿战备次数×2；驾驶证：保底载具次数×2；拾荒者：保底激活血量与CD倍率
		if perk_name == "perk_precision_call_in" then
			local em = type(state) == "table" and state.entity_manager
			local inv_comp = em and em.components and em.components.inventory

			duplicate_blue_cd_stratagems(unit, state, inv_comp)
		elseif perk_name == "perk_fortress_core" and type(BP.apply_fortress_unlimited_turrets) == "function" then
			local em = type(state) == "table" and state.entity_manager
			local inv_comp = em and em.components and em.components.inventory

			BP.apply_fortress_unlimited_turrets(unit, state, inv_comp)
		elseif perk_name == "perk_driver_license" and type(BP.apply_driver_vehicle_2x) == "function" then
			local em = type(state) == "table" and state.entity_manager
			local inv_comp = em and em.components and em.components.inventory

			BP.apply_driver_vehicle_2x(unit, state, inv_comp)
		elseif perk_name == "perk_scavenger" then
			if type(BP.scav_active_units) == "table" then
				BP.scav_active_units[unit] = true
			end

			if type(BP.apply_scavenger_cd) == "function" then
				BP.apply_scavenger_cd(unit, state)
			end

			if type(BP.apply_scavenger_regen) == "function" then
				BP.apply_scavenger_regen(unit, state)
			end
		end

		-- 装填大师：出生主/副武器直接满备弹；激光瞄准/拾荒者：立刻套用武器加成
		local inv = EntityAux.has_component(unit, "inventory") and EntityAux.state_master(unit, "inventory")

		if type(inv) == "table" then
			local rm = (perk_name == "perk_reload_master")

			if inv.primary_weapon then
				apply_weapon_perk_mods(state, inv.primary_weapon, perk_name, rm, false, unit)
			end

			if inv.sidearm_weapon then
				apply_weapon_perk_mods(state, inv.sidearm_weapon, perk_name, rm, false, unit)
			end
		end
	end

	-- 载具/机甲装填 HUD：与普通武器（如 M25）完全一致，不画文字解释，直接在 HUD 武器图标上做从左到右的暗底→亮色填充进度
	local function draw_veh_ammo_gauge(wunit, wst, gui, fade, hud_settings, offset, blink_t, reload_pct)
		local wi = type(wst) == "table" and wst.weapon_info
		local hi = type(wst) == "table" and wst.hud_info

		if type(wi) ~= "table" or type(hi) ~= "table" or not hi.mag_icon then
			return
		end

		offset = offset or Vector3.zero()

		local pos = Vector3Aux.unbox(hud_settings.equipment_info.ammo_icon.position) + offset
		local sz = Vector2Aux.unbox(hud_settings.equipment_info.ammo_icon.size)
		local uv_start = tonumber(hi.ammo_fill_uv_start) or 1
		local uv_end = tonumber(hi.ammo_fill_uv_end) or 0
		local mag_icon = hi.mag_icon

		if type(reload_pct) == "number" then
			-- 正在装填这一臂：弹匣图标同步做柔和进度填充，区分双臂机甲正在装哪一侧
			local frac = math.max(0, math.min(1, reload_pct)) * 0.9 + 0.05
			local fill = uv_end + frac * (uv_start - uv_end)

			gui:image(mag_icon .. "_fill", pos, Vector2(sz.x, sz.y * fill), Color(255 * fade, 255, 225, 120), Vector2(0, 1 - fill), Vector2(1, 1))
			gui:image(mag_icon .. "_bg", pos, sz, Color(190 * fade, 255, 255, 255))

			return
		end

		local rounds = tonumber(wst.rounds) or 0
		local cap = tonumber(wi.magazine_capacity) or 1
		local ratio = math.max(0, math.min(1, rounds / math.max(1, cap)))
		local frac = ratio * 0.9 + 0.05
		local col = Color(255 * fade, 255, 255, 255)

		if ratio < 0.25 and rounds < 10 then
			local b = (tonumber(blink_t) or 0) % 1

			col = Color(255 * fade, 255, 64 + 196 * b, 64 + 196 * b)
		end

		local fill = uv_end + frac * (uv_start - uv_end)

		gui:image(mag_icon .. "_fill", pos, Vector2(sz.x, sz.y * fill), col, Vector2(0, 1 - fill), Vector2(1, 1))
		gui:image(mag_icon .. "_bg", pos, sz, col)
	end

	local function draw_veh_weapon_icon_sweep(wst, gui, fade, hud_settings, offset, reload_pct)
		local hi = type(wst) == "table" and wst.hud_info

		if type(hi) ~= "table" or not hi.weapon_icon then
			return
		end

		offset = offset or Vector3.zero()

		local pos = Vector3Aux.unbox(hud_settings.equipment_info.current_weapon_icon.position) + offset
		local sz = Vector2Aux.unbox(hud_settings.equipment_info.current_weapon_icon.size)
		local wicon = hi.weapon_icon

		if type(reload_pct) == "number" then
			-- 完全对齐原版 Hud.draw_weapon_icon（如 M25 换弹）：暗底整图 + 从左到右亮色填装进度
			local uv_s = tonumber(hi.reload_uv_start) or 0.05
			local uv_e = tonumber(hi.reload_uv_end) or 0.9
			local fill = uv_s + math.max(0, math.min(1, reload_pct)) * (uv_e - uv_s)

			gui:image(wicon, pos, sz, Color(60 * fade, 255, 255, 255))
			gui:image(wicon, pos, Vector2(sz.x * fill, sz.y), Color(255 * fade, 255, 255, 255), Vector2(0, 0), Vector2(fill, 1))
		else
			gui:image(wicon, pos, sz, Color(255 * fade, 255, 255, 255))
		end
	end

	local function get_seat_weapons_for_player(vstate, player_unit)
		local ss = type(vstate) == "table" and vstate.seat_state

		if type(ss) ~= "table" or type(ss.seated_units) ~= "table" or type(ss.seat_weapon_units) ~= "table" then
			return nil
		end

		local seat_idx = nil

		for idx, u in pairs(ss.seated_units) do
			if u == player_unit then
				seat_idx = idx

				break
			end
		end

		if not seat_idx then
			return nil
		end

		local out = {}
		local map = ss.weapon_index_to_seat

		for i, wu in ipairs(ss.seat_weapon_units) do
			if type(map) == "table" and map[i] == seat_idx then
				out[#out + 1] = wu
			end
		end

		return out
	end

	local function hook_vehicle_reload_hud()
		local vc = rawget(_G, "VehicleComponent")

		if type(vc) ~= "table" or type(vc.draw_hud) ~= "function" or rawget(vc, "_hb_bp_rl_hud") then
			return
		end

		local orig_dh = vc.draw_hud

		vc.draw_hud = function(self, ctx_pair, gui, fade, arg4, arg5, arg6, hud_settings, player_unit, ...)
			local rl = active() and player_unit and BP.veh_reloads[player_unit]
			local vunit = type(ctx_pair) == "table" and ctx_pair[1]
			local vctx = type(ctx_pair) == "table" and ctx_pair[2]

			if not rl or rl.remain <= 0 or not vunit or rl.vehicle ~= vunit
					or type(vctx) ~= "table" or type(vctx.state) ~= "table" or not gui or not hud_settings then
				return orig_dh(self, ctx_pair, gui, fade, arg4, arg5, arg6, hud_settings, player_unit, ...)
			end

			local ok = pcall(function()
				local vstate = vctx.state
				local vinfo = vstate.vehicle_info or {}
				local pct = math.max(0, math.min(1, 1 - rl.remain / math.max(0.01, rl.total)))
				local f = tonumber(fade) or 1
				local blink_t = vstate.low_ammo_blink_timer or 0
				local weapons = get_seat_weapons_for_player(vstate, player_unit)

				if weapons and #weapons > 0 then
					if #weapons == 1 then
						local wu = weapons[1]

						if wu and Unit.alive(wu) and EntityAux.has_interface(wu, "weapon") then
							local wst = EntityAux.state_master_interface(wu, "weapon") or EntityAux.state_interface(wu, "weapon")

							if wst then
								local this_pct = is_weapon_reload_locked(wu) and pct or nil

								draw_veh_weapon_icon_sweep(wst, gui, f, hud_settings, nil, this_pct)
								draw_veh_ammo_gauge(wu, wst, gui, f, hud_settings, nil, blink_t, nil)
							end
						end
					else
						local ammo_w = hud_settings.equipment_info.ammo_icon.size.x
						local ammo_off = Vector3.zero()
						local reload_arm_u = rl.is_exo and rl.arm and rl.arm.unit or nil
						local first_locked_u = nil

						for i, wu in ipairs(weapons) do
							local wst = (wu and Unit.alive(wu)) and (EntityAux.state_master_interface(wu, "weapon") or EntityAux.state_interface(wu, "weapon"))

							if wst then
								local is_this = is_weapon_reload_locked(wu)

								if is_this and not first_locked_u then
									first_locked_u = wu
								end

								draw_veh_ammo_gauge(wu, wst, gui, f, hud_settings, ammo_off, blink_t, is_this and pct or nil)
								ammo_off.x = ammo_off.x + ammo_w
							end
						end

						-- 枪械图标：优先用正在装填那一臂/对应炮塔的图标做 M25 同款颜色进度填装
						local icon_wep = reload_arm_u or first_locked_u or weapons[1]
						local icon_wst = (icon_wep and Unit.alive(icon_wep))
							and (EntityAux.state_master_interface(icon_wep, "weapon") or EntityAux.state_interface(icon_wep, "weapon"))
							or (weapons[1] and (EntityAux.state_master_interface(weapons[1], "weapon") or EntityAux.state_interface(weapons[1], "weapon")))

						if icon_wst then
							draw_veh_weapon_icon_sweep(icon_wst, gui, f, hud_settings, Vector3((#weapons - 1) * ammo_w, 0, 0), (reload_arm_u or first_locked_u) and pct or nil)
						end
					end
				elseif vinfo.vehicle_type == "exosuit" then
					-- EXO-44 步行者：机枪图标 + 弹匣 + 8 枚导弹图标
					local exo_inv = EntityAux.has_component(vunit, "exosuit_inventory") and EntityAux.state(vunit, "exosuit_inventory")
					local reloading_missiles = (rl.is_exo and rl.arm and rl.arm.kind == "exo_missiles") == true

					if exo_inv and Unit.alive(exo_inv.held_stratagem) then
						orig_dh(self, ctx_pair, gui, fade, arg4, arg5, arg6, hud_settings, player_unit)

						return
					end

					if EntityAux.has_component(vunit, "firearm") then
						local wst = EntityAux.state_master_interface(vunit, "weapon") or EntityAux.state_interface(vunit, "weapon")

						if wst then
							draw_veh_weapon_icon_sweep(wst, gui, f, hud_settings, nil, reloading_missiles and nil or pct)
							draw_veh_ammo_gauge(vunit, wst, gui, f, hud_settings, nil, blink_t, nil)
						end
					end

					if exo_inv then
						local hs = rawget(_G, "HudSettings")
						local gi = hs and hs.settings and hs.settings.player_hud and hs.settings.player_hud.exosuit_info and hs.settings.player_hud.exosuit_info.grenade_icon

						if gi then
							local gsz = Vector2Aux.unbox(gi.size)
							local gpos = Vector3Aux.unbox(gi.position)
							local gx = gpos.x - gsz.x
							local gy = gpos.y
							local gz = gpos.z
							local cur_g = tonumber(exo_inv.num_grenades) or 0
							local prog_g = pct * 8

							for idx = 1, 8 do
								local p3 = Vector3(gx, gy, gz)

								if reloading_missiles then
									-- 导弹装填：逐枚暗底→亮色填装进度（同武器换弹填充感）
									if idx <= math.floor(prog_g) then
										gui:image("grenade_02", p3, gsz, Color(255 * f, 255, 255, 255))
									elseif idx == math.floor(prog_g) + 1 then
										local frac = prog_g - math.floor(prog_g)

										gui:image("grenade_02", p3, gsz, Color(60 * f, 255, 255, 255))

										if frac > 0.02 then
											gui:image("grenade_02", p3, Vector2(gsz.x * frac, gsz.y), Color(255 * f, 255, 255, 255), Vector2(0, 0), Vector2(frac, 1))
										end
									else
										gui:image("grenade_02", p3, gsz, Color(60 * f, 255, 255, 255))
									end
								else
									local col = cur_g < idx and Color(255 * f, 128, 128, 128) or Color(255 * f, 255, 255, 255)

									gui:image("grenade_02", p3, gsz, col)
								end

								if (idx - 1) % 2 == 0 then
									gx = gx - gsz.x
								else
									gx = gx + gsz.x
									gy = gy + (tonumber(gi.y_offset) or 0)
								end
							end
						end
					end
				else
					orig_dh(self, ctx_pair, gui, fade, arg4, arg5, arg6, hud_settings, player_unit)
				end
			end)

			if not ok then
				return orig_dh(self, ctx_pair, gui, fade, arg4, arg5, arg6, hud_settings, player_unit, ...)
			end
		end

		vc._hb_bp_rl_hud = true
	end

	-- ----------------------------------------------------------------------
	-- 7. 静默协议（原「我很神秘」）：
	--    - 脱战持续 8s 进入烟雾级隐身；
	--    - 2 米范围内存在敌军持续 3s 才会被发现；
	--    - 仅开枪、丢出战备球、扶人（以及死亡/倒地/乘载具/受击）破隐并重计 8s；
	--    - 消音「忍者」冲锋枪（SMG-34）开枪不立刻破隐，但在 5s 滑动窗口内造成伤害累计超过 3s 即破隐；
	--    - 破隐后的前 1.5s 武器伤害 +100%（×2）；
	--    - HUD 战备栏旁绘制同款 CD 小贴图
	-- ----------------------------------------------------------------------
	local MYST_CD = 8.0
	local MYST_LOCAL_HOLD = 1.0 -- 别人电脑上本地判了破隐后，这么久内不被本人「还在隐身」盖回去（等本人的更新到）
	local MYST_NEAR_ENEMY_R = 2.0
	local MYST_DETECT_TIME = 3.0
	local MYST_AMBUSH_DURATION = 1.5
	local MYST_NINJA_WINDOW = 5.0
	local MYST_NINJA_BREAK_TIME = 3.0
	local MYST_NINJA_HIT_CREDIT = 0.12
	local MYST_NINJA_MERGE_GAP = 0.25
	local MYST_FIRE_STATES = {
		CharacterStateFire = true,
		CharacterStateWalkFire = true,
		CharacterStateAimFire = true,
		CharacterStateAimWalkFire = true,
		CharacterStateDownedAimFire = true,
	}

	BP.mysterious = BP.mysterious or setmetatable({}, { __mode = "k" }) -- avatar_unit -> { cd, stealthed, exposed_flash, near_enemy_t, ambush_t, last_hp, ninja_clock, ninja_spans, ninja_dmg_t }
	BP.mysterious_targets = {}

	local function hook_mysterious_targeting()
		local component = rawget(_G, "EnemyTargetComponent")

		if type(component) ~= "table" or type(component.command_master) ~= "function"
				or component._hb_mysterious_targeting then
			return
		end

		local original = component.command_master
		component.command_master = function(self, unit, context, command, ...)
			local record = BP.mysterious_targets[unit]
			if record and record.game == game_state() and record.context == context
					and record.state == context.state and not record.publishing
					and (command == "enable" or command == "disable") then
				record.restore = command == "enable"
				if BP.is_unit_mysterious_stealthed(unit) then
					command = "disable"
				end
			end
			return original(self, unit, context, command, ...)
		end
		component._hb_mysterious_targeting = true
	end

	function BP.sync_mysterious_targeting(state, enabled)
		hook_mysterious_targeting()
		-- 2026-12-10 性能：每帧都调；没人带「我很神秘」也没有待还原的记录时直接返回（不再每帧建 publish 闭包、跑空 pairs）
		if next(BP.mysterious_targets) == nil and (not enabled or next(BP.mysterious) == nil) then
			return
		end
		local manager = type(state) == "table" and state.entity_manager
		local controller = manager and manager.components and manager.components.enemy_target
		local component = rawget(_G, "EnemyTargetComponent")
		local function publish(unit, record, value)
			if not controller or not component or type(component.command_master) ~= "function" then
				return false
			end
			record.publishing = true
			local ok, err = pcall(component.command_master, controller, unit, record.context,
				value and "enable" or "disable")
			record.publishing = nil
			if not ok then
				log("mysterious targeting: " .. tostring(err))
			end
			return ok
		end

		for unit, record in pairs(BP.mysterious_targets) do
			local context = master_ctx(state, "enemy_target", unit)
			if record.game ~= state or context ~= record.context or context.state ~= record.state then
				BP.mysterious_targets[unit] = nil
			elseif not Unit.alive(unit) then
				BP.mysterious_targets[unit] = nil
			elseif not enabled or not BP.is_unit_mysterious_stealthed(unit) then
				if publish(unit, record, record.restore) then
					BP.mysterious_targets[unit] = nil
				end
			end
		end

		if not enabled then
			return
		end
		for unit in pairs(BP.mysterious) do
			local context = master_ctx(state, "enemy_target", unit)
			if context and type(context.state) == "table" and type(context.state.targetable) == "boolean"
					and BP.is_unit_mysterious_stealthed(unit) then
				local record = BP.mysterious_targets[unit]
				if not record then
					record = { game = state, context = context, state = context.state,
						restore = context.state.targetable }
					BP.mysterious_targets[unit] = record
				end
				if not record.applied or context.state.targetable ~= false then
					record.applied = publish(unit, record, false)
				end
			end
		end
	end

	local function is_ninja_smg_unit(wep)
		return wep ~= nil and Unit.alive(wep) and unit_path_of(wep):find("wep_submachinegun_03") ~= nil
	end

	local function prune_and_sum_ninja_spans(rec)
		local spans = rec and rec.ninja_spans

		if type(spans) ~= "table" or #spans == 0 then
			if type(rec) == "table" then
				rec.ninja_dmg_t = 0
			end

			return 0
		end

		local now = tonumber(rec.ninja_clock) or 0
		local win_start = now - MYST_NINJA_WINDOW
		local kept = {}
		local total = 0

		for i = 1, #spans do
			local sp = spans[i]

			if type(sp) == "table" and sp[2] > win_start then
				local s = sp[1] < win_start and win_start or sp[1]
				local e = sp[2] > now and now or sp[2]

				if e > s then
					total = total + (e - s)
				end

				kept[#kept + 1] = sp
			end
		end

		rec.ninja_spans = kept
		rec.ninja_dmg_t = total

		return total
	end

	function BP.record_ninja_stealth_damage(owner)
		if not active() or not owner or not Unit.alive(owner) then
			return
		end

		local rec = BP.mysterious[owner]

		if type(rec) ~= "table" or not rec.stealthed then
			return
		end

		local now = tonumber(rec.ninja_clock) or 0
		local spans = rec.ninja_spans

		if type(spans) ~= "table" then
			spans = {}
			rec.ninja_spans = spans
		end

		local s = now - MYST_NINJA_HIT_CREDIT
		local e = now
		local last = spans[#spans]

		if type(last) == "table" and (last[2] + MYST_NINJA_MERGE_GAP) >= now then
			if e > last[2] then
				last[2] = e
			end
		else
			spans[#spans + 1] = { s, e }
		end

		local total = prune_and_sum_ninja_spans(rec)

		if total > MYST_NINJA_BREAK_TIME then
			BP.break_mysterious(owner, true, true)
		end
	end

	local function is_wielding_ninja_smg(unit, cst)
		if not unit or not Unit.alive(unit) then
			return false
		end

		local cw = type(cst) == "table" and cst.current_weapon or nil

		if is_ninja_smg_unit(cw) then
			return true
		end

		if EntityAux.has_component(unit, "inventory") then
			local inv = EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")

			if type(inv) == "table" and is_ninja_smg_unit(inv.current_weapon) then
				return true
			end
		end

		return false
	end

	function BP.break_mysterious(unit, flash_red, grant_ambush)
		local rec = unit and BP.mysterious[unit]

		if type(rec) == "table" then
			if rec.stealthed and grant_ambush ~= false then
				rec.ambush_t = MYST_AMBUSH_DURATION
			end

			rec.stealthed = false
			rec.cd = MYST_CD
			rec.hold = MYST_LOCAL_HOLD
			rec.ninja_spans = {}
			rec.ninja_dmg_t = 0
			BP.sync_mysterious_targeting(game_state(), active())

			if flash_red then
				rec.exposed_flash = 0.65
			end
		end
	end

	function BP.is_unit_mysterious_stealthed(unit)
		if not active() or not unit or not Unit.alive(unit) then
			return false
		end

		local rec = BP.mysterious[unit]

		return type(rec) == "table" and rec.stealthed == true
	end

	function BP.is_mysterious_ambush(unit)
		if not active() or not unit or not Unit.alive(unit) then
			return false
		end

		local rec = BP.mysterious[unit]

		return type(rec) == "table" and (tonumber(rec.ambush_t) or 0) > 0
	end

	local function find_new_smoke_cloud_for_unit(state, ux, uy, used_smokes)
		local em = type(state) == "table" and state.entity_manager
		local sgrp = type(em) == "table" and em.component_name_to_contexts and em.component_name_to_contexts.spawn_area_effect

		if type(sgrp) ~= "table" then
			return nil
		end

		for _, side in ipairs({ "master", "slave" }) do
			local tbl = sgrp[side]

			if type(tbl) == "table" then
				for su, ctx in pairs(tbl) do
					if su and Unit.alive(su) and not (used_smokes and used_smokes[su]) then
						local p = unit_path_of(su)

						if p:find("smoke") ~= nil then
							local st = type(ctx) == "table" and ctx.state or nil
							local is_act = (type(st) ~= "table")
								or (st.field_active == true)
								or (((tonumber(st.time_until_activation) or 0) <= 0.15)
									and ((tonumber(st.time_until_end) or 1) > 0))

							if is_act then
								local spos = nil
								local okp, wpos = pcall(Unit.world_position, su, 0)

								if okp and wpos and (wpos.x ~= 0 or wpos.y ~= 0 or wpos.z ~= 0) then
									spos = wpos
								elseif type(st) == "table" and type(st.position) == "table" and type(st.position.x) == "number" then
									if Vector3Aux and type(Vector3Aux.unbox) == "function" then
										local okb, upos = pcall(Vector3Aux.unbox, st.position)

										if okb and upos then
											spos = upos
										end
									else
										spos = st.position
									end
								else
									spos = okp and wpos or nil
								end

								if spos then
									local rad = (type(st) == "table" and type(st.explosive_info) == "table" and tonumber(st.explosive_info.blast_radius))
										or (type(ctx) == "table" and type(ctx.settings) == "table" and type(ctx.settings.explosive_info) == "table" and tonumber(ctx.settings.explosive_info.blast_radius))
										or 6.0
									local dx = spos.x - ux
									local dy = spos.y - uy

									if dx * dx + dy * dy <= rad * rad then
										return su
									end
								end
							end
						end
					end
				end
			end
		end

		return nil
	end

	local function has_enemy_within_2m(state, ux, uy)
		local em = type(state) == "table" and state.entity_manager
		local egrp = type(em) == "table" and em.component_name_to_contexts and em.component_name_to_contexts.enemy

		if type(egrp) ~= "table" then
			return false
		end

		for _, side in ipairs({ "master", "slave" }) do
			local tbl = egrp[side]

			if type(tbl) == "table" then
				for eunit, context in pairs(tbl) do
					if Unit.alive(eunit) then
						local hst = EntityAux.has_component(eunit, "health") and EntityAux.state(eunit, "health")

						if not (type(hst) == "table" and hst.is_dead) then
							local oke, epos = pcall(Unit.world_position, eunit, 0)

							if oke and epos then
								local dx = epos.x - ux
								local dy = epos.y - uy
								local settings = type(context) == "table" and context.settings
								local radius = type(settings) == "table" and tonumber(settings.unit_radius)
								if not radius then
									local lsm = rawget(_G, "LuaSettingsManager")
									local ok_settings, unit_settings = false, nil
									if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
										ok_settings, unit_settings = pcall(lsm.get_settings_by_unit, lsm, eunit)
									end
									if ok_settings and type(unit_settings) == "table" then
										radius = tonumber(unit_settings.unit_radius)
									end
								end
								if not radius or radius < 0 or radius ~= radius or radius == math.huge then
									radius = 0
								end
								local range = MYST_NEAR_ENEMY_R + radius

								if dx * dx + dy * dy <= range * range then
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

	local function is_unit_firing_weapon(unit)
		if not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
			return false
		end

		local inv = EntityAux.state_master(unit, "inventory") or EntityAux.state(unit, "inventory")
		local wep = type(inv) == "table" and inv.current_weapon

		if not wep or not Unit.alive(wep) then
			return false
		end

		local okw, wst = pcall(EntityAux.state_interface, wep, "weapon")

		if okw and type(wst) == "table" then
			if wst.firing_auto == true or wst.firing_single == true or wst.firing == true then
				return true
			end
		end

		return false
	end

	local function is_unit_reviving(unit, cst)
		if type(cst) ~= "table" then
			return false
		end

		local cur_st = cst.current_state
		local st_name = type(cur_st) == "table" and cur_st.name or nil

		if st_name ~= "CharacterStateInteract" then
			return false
		end

		local ist = cst.interactor_state

		if type(ist) ~= "table" and EntityAux.has_component(unit, "interactor") then
			ist = EntityAux.state_master(unit, "interactor") or EntityAux.state(unit, "interactor")
		end

		local ev = type(ist) == "table" and ist.interact_event

		return type(ev) == "string" and ev:sub(1, 7) == "help_up"
	end

	-- 2026-12-03 用户反馈：队友视角的静默协议 CD 有时显示已隐身、本人其实没隐身。
	--   原因：每台电脑各自按本地看到的东西猜每个人隐没隐身，队友电脑上看不准（开火状态、2 米敌人位置、丢球都靠猜）。
	--   改：本人电脑说了算——每个本机玩家的「隐身中 0/1」写进自己的 Steam 成员数据 hb_my（"槽位:0/1,..."，只在变了时写）；
	--   别人电脑读到就照它：本人说隐身才算隐身，本人说没隐身时本地 CD 最多走到 0.1 秒等本人确认。
	--   读不到（原版 / 老版本 HellBox / 局域网）照旧本地猜。房主这边敌人认不认得出她也跟着本人走。
	local MYST_MEMBER_KEY = "hb_my"

	local function myst_lobby()
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby
		local sl = rawget(_G, "SteamLobby")

		if type(lobby) == "table" and lobby.lobby and lobby.backend_type == "STEAM" and type(sl) == "table" then
			return lobby, sl
		end

		return nil, nil
	end

	local function publish_mysterious(entries)
		local want = table.concat(entries, ",")
		local lobby, sl = myst_lobby()

		if not lobby or type(sl.set_member_data) ~= "function" then
			return
		end

		if BP._myst_pub ~= want or BP._myst_pub_lobby ~= lobby.lobby then
			if pcall(sl.set_member_data, lobby.lobby, MYST_MEMBER_KEY, want) then
				BP._myst_pub = want
				BP._myst_pub_lobby = lobby.lobby
			end
		end
	end

	BP.publish_mysterious = publish_mysterious

	-- 返回 true / false = 本人电脑说的；nil = 读不到
	local function read_remote_mysterious(go, slot_idx)
		local lobby, sl = myst_lobby()

		if not lobby or not go or type(sl.member_data) ~= "function" then
			return nil
		end

		local ok_o, peer = pcall(go.owner, go)

		if not ok_o or not peer then
			return nil
		end

		local ok_m, raw = pcall(sl.member_data, lobby.lobby, peer, MYST_MEMBER_KEY)

		if not ok_m or type(raw) ~= "string" or raw == "" then
			return nil
		end

		local only, count = nil, 0

		for s_idx, bit in raw:gmatch("(%d+):([01])") do
			count = count + 1
			only = (bit == "1")

			if slot_idx ~= nil and tonumber(s_idx) == tonumber(slot_idx) then
				return bit == "1"
			end
		end

		if count == 1 then
			return only
		end

		return nil
	end

	-- 别人电脑上：按本人电脑同步来的状态改本地记录
	local function apply_remote_mysterious(rec, pub, dt)
		local prev = rec.pub_last

		rec.pub_last = pub
		rec.hold = math.max(0, (tonumber(rec.hold) or 0) - dt)

		if pub then
			-- 本地刚因为开火 / 受击等事件判了破隐（hold 内）而本人还没更新：先按本地的；本人新进隐身或过了 hold 就照本人
			if not rec.stealthed and (prev ~= true or rec.hold <= 0) then
				rec.stealthed = true
				rec.cd = 0
				rec.ninja_spans = {}
				rec.ninja_dmg_t = 0
			end
		else
			if rec.stealthed then
				-- 本人已破隐、本地还没看出来：补一次破隐（破隐增伤窗口照给）
				rec.ambush_t = MYST_AMBUSH_DURATION
				rec.stealthed = false
				rec.cd = MYST_CD
				rec.ninja_spans = {}
				rec.ninja_dmg_t = 0
			elseif rec.cd > 0 then
				rec.cd = math.max(0, rec.cd - dt)
			end

			if rec.cd < 0.1 then
				rec.cd = 0.1
			end
		end
	end

	local function update_mysterious(state, dt)
		local seen = {}
		local pub_entries = {}

		for _, p in pairs(state.players or {}) do
			local go = p.player_go
			local unit = BP._any_avatar(go)

			if unit and Unit.alive(unit) and EntityAux.has_component(unit, "character")
					and get_perk(unit, state) == "perk_mysterious" then
				seen[unit] = true

				local rec = BP.mysterious[unit]

				if not rec then
					rec = {
						cd = MYST_CD,
						stealthed = false,
						exposed_flash = 0,
						near_enemy_t = 0,
						ambush_t = 0,
						last_hp = nil,
						ninja_clock = 0,
						ninja_spans = {},
						ninja_dmg_t = 0,
					}
					BP.mysterious[unit] = rec
				end

				rec.ninja_clock = (tonumber(rec.ninja_clock) or 0) + dt

				if rec.stealthed then
					prune_and_sum_ninja_spans(rec)
				elseif rec.ninja_dmg_t and rec.ninja_dmg_t > 0 then
					rec.ninja_spans = {}
					rec.ninja_dmg_t = 0
				end

				if rec.exposed_flash > 0 then
					rec.exposed_flash = math.max(0, rec.exposed_flash - dt)
				end

				if (rec.ambush_t or 0) > 0 then
					rec.ambush_t = math.max(0, rec.ambush_t - dt)
				end

				-- 本人电脑说了算（见 apply_remote_mysterious）；本机玩家照常本地判，并写进成员数据
				local ok_own, owned = pcall(go.owned, go)
				local s_idx = BP._go_index(go)
				local is_own = ok_own and owned == true
				local synced = nil

				if not is_own then
					synced = read_remote_mysterious(go, s_idx)
				end

				if synced ~= nil then
					local hst_r = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health")

					rec.last_hp = type(hst_r) == "table" and tonumber(hst_r.hitpoints) or rec.last_hp
					rec.near_enemy_t = 0
					apply_remote_mysterious(rec, synced, dt)
				else
					local hst = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health")
					local cst = EntityAux.state_master(unit, "character") or EntityAux.state(unit, "character")
					local okp, pos = pcall(Unit.world_position, unit, 0)
					local cur_hp = type(hst) == "table" and tonumber(hst.hitpoints) or nil
					local broken = false
					local flash_red = false
					local grant_ambush = true

					-- 1) 死亡 / 倒地 / 乘载具或机甲：直接破隐（不触发破隐增伤）
					if not okp or not pos or (type(hst) == "table" and (hst.is_dead or hst.is_downed)) then
						broken = true
						grant_ambush = false
					elseif type(cst) == "table" and (cst.is_seated or cst.current_seat_unit) then
						broken = true
						grant_ambush = false
					end

					-- 2) 受到伤害：立即显形并重计 8s
					if not broken and cur_hp and rec.last_hp and cur_hp < rec.last_hp - 0.1 then
						broken = true
						flash_red = true
					end

					if cur_hp then
						rec.last_hp = cur_hp
					end

					-- 3) 仅开枪、丢出战备球、扶人破隐（消音「忍者」冲锋枪开枪不破隐）；换弹/近战/普通投雷/输战备码/互动终端/搬箱/跑跳扑瞄等均不破隐
					if not broken then
						local cur_st = type(cst) == "table" and cst.current_state or nil
						local st_name = type(cur_st) == "table" and cur_st.name or nil

						if not is_wielding_ninja_smg(unit, cst)
								and ((st_name and MYST_FIRE_STATES[st_name])
									or (type(cst) == "table" and cst.is_firing)
									or is_unit_firing_weapon(unit)) then
							broken = true
						elseif st_name == "CharacterStateStratagemsThrow"
								and type(cst) == "table" and (cst.has_thrown or cst.throw_done) then
							broken = true
						elseif is_unit_reviving(unit, cst) then
							broken = true
						end
					end

					-- 3B) 烟雾联动：踏入生效中的烟雾区（烟雾手雷 / 雷鸣者烟雾弹幕）立即进入静默隐身（每团烟雾实体对同一潜兵仅触发 1 次秒进隐身，防站烟内无限连刷破隐双倍伤害）
					local smoke_entered = false

					if not broken and okp and pos then
						rec.used_smokes = rec.used_smokes or setmetatable({}, { __mode = "k" })

						if not rec.stealthed then
							local su = find_new_smoke_cloud_for_unit(state, pos.x, pos.y, rec.used_smokes)

							if su then
								rec.used_smokes[su] = true
								rec.cd = 0
								rec.stealthed = true
								rec.near_enemy_t = 0
								rec.exposed_flash = 0
								rec.ninja_spans = {}
								rec.ninja_dmg_t = 0
								smoke_entered = true
							end
						end
					end

					-- 4) 2 米内持续 3 秒才被发现：离开 2 米则重置发现计时（新进烟雾当帧豁免并清零贴脸计时；已隐身时若贴脸即将破隐且脚下有未消耗新烟也可刷新一次）
					if not smoke_entered then
						if okp and pos and has_enemy_within_2m(state, pos.x, pos.y) then
							rec.near_enemy_t = (rec.near_enemy_t or 0) + dt

							if rec.near_enemy_t >= MYST_DETECT_TIME then
								rec.used_smokes = rec.used_smokes or setmetatable({}, { __mode = "k" })
								local rescue_su = (not broken) and find_new_smoke_cloud_for_unit(state, pos.x, pos.y, rec.used_smokes) or nil

								if rescue_su then
									rec.used_smokes[rescue_su] = true
									rec.near_enemy_t = 0
								else
									broken = true
									flash_red = true
								end
							end
						else
							rec.near_enemy_t = 0
						end
					end

					if broken then
						if rec.stealthed and grant_ambush then
							rec.ambush_t = MYST_AMBUSH_DURATION
						end

						if rec.stealthed and flash_red then
							rec.exposed_flash = 0.65
						elseif flash_red then
							rec.exposed_flash = math.max(rec.exposed_flash, 0.35)
						end

						rec.stealthed = false
						rec.cd = MYST_CD
						rec.ninja_spans = {}
						rec.ninja_dmg_t = 0
					else
						if rec.cd > 0 then
							rec.cd = math.max(0, rec.cd - dt)
						end

						local was_stealthed = rec.stealthed == true
						rec.stealthed = (rec.cd <= 0)

						if rec.stealthed and not was_stealthed then
							rec.ninja_spans = {}
							rec.ninja_dmg_t = 0
						end
					end
				end

				if is_own then
					pub_entries[#pub_entries + 1] = tostring(tonumber(s_idx) or 0) .. ":" .. (rec.stealthed and "1" or "0")
				end
			end
		end

		table.sort(pub_entries)
		publish_mysterious(pub_entries)

		for u in pairs(BP.mysterious) do
			if not seen[u] then
				BP.mysterious[u] = nil
			end
		end
	end

	local function weapon_owner_of(wep, ctx)
		local st = type(ctx) == "table" and ctx.state

		if type(st) == "table" then
			if st.owner_unit and Unit.alive(st.owner_unit) then
				return st.owner_unit
			end

			if st.last_wielder and Unit.alive(st.last_wielder) then
				return st.last_wielder
			end
		end

		if wep and Unit.alive(wep) and EntityAux.has_component(wep, "equipment") then
			local est = EntityAux.state(wep, "equipment")

			if type(est) == "table" then
				local w = est.wielder or est.owner_unit

				if w and Unit.alive(w) then
					return w
				end
			end
		end

		return nil
	end

	local function hook_mysterious_damage_and_hud()
		-- A) 受击立即破隐 + 统一攻击端伤害倍率（静默协议破隐前1.5s ×2 / 阵地核心 ±25% / 拾荒者 70%+5%/样本 / 轨道火力权限 红战备+25%）
		--    同时覆盖房主 command_master 与客机 filter_slave_command
		local hc = rawget(_G, "HealthComponent")

		if type(hc) == "table" and type(hc.command_master) == "function" and not rawget(hc, "_hb_bp_myst_dmg") then
			BP._myst_hc_pool = BP._myst_hc_pool or {}
			BP._myst_hc_depth = 0
			BP._myst_hc_pre = function(self, unit, ctx, command_name, data)
				if unit and Unit.alive(unit) and BP.mysterious[unit] then
					BP.break_mysterious(unit, true, true)
				end

				if command_name == "request_do_damage" and type(data) == "table" then
					local own = data.owner_unit
					if own and own ~= unit and (tonumber(data.damage_hitpoints) or 0) > 0
							and BP.is_unit_mysterious_stealthed(own) and is_wielding_ninja_smg(own, nil) then
						BP.record_ninja_stealth_damage(own)
					end
					return nil
				end

				if command_name == "do_damage" and type(data) == "table" and type(BP.compute_outgoing_damage_mult) == "function" then
					local atk = data.attacker_unit or data.weapon_unit
					local own = data.owner_unit
					local replaced = false

					-- A/RX-34 轨道炮炮台处于阵地核心加成内时，兜底确保反重甲（无视重甲减免）
					if atk and Unit.alive(atk) and type(BP.is_fortress_railcannon_boosted) == "function"
							and BP.is_fortress_railcannon_boosted(atk) then
						data = shallow_copy(data)
						data.ignore_armor = true
						data.armorignore = true
						replaced = true
					end

					local om = BP.compute_outgoing_damage_mult(unit, data)
					local ninja_hit = own and own ~= unit and is_ninja_smg_unit(atk) and BP.is_unit_mysterious_stealthed(own)

					if (type(om) == "number" and om ~= 1.0) or ninja_hit then
						BP._myst_hc_depth = BP._myst_hc_depth + 1
						local d = BP._myst_hc_depth
						local slot = BP._myst_hc_pool[d]
						if not slot then
							slot = {}
							BP._myst_hc_pool[d] = slot
						end
						slot.prev_t = BP._dmg_mult_target
						slot.prev_v = BP._dmg_mult_val
						slot.prev_nt = BP._ninja_hit_target
						slot.prev_no = BP._ninja_hit_owner

						if type(om) == "number" and om ~= 1.0 then
							BP._dmg_mult_target = unit
							BP._dmg_mult_val = om
						end
						if ninja_hit then
							BP._ninja_hit_target = unit
							BP._ninja_hit_owner = own
						end
						if replaced then
							return "data", data, d
						end
						return nil, nil, d
					end
					if replaced then
						return "data", data
					end
				end
				return nil
			end
			BP._myst_hc_post = function(self, unit, ctx, command_name, data, a6, orig_cm, d)
				local slot = BP._myst_hc_pool[d]
				if slot then
					BP._dmg_mult_target = slot.prev_t
					BP._dmg_mult_val = slot.prev_v
					BP._ninja_hit_target = slot.prev_nt
					BP._ninja_hit_owner = slot.prev_no
					slot.prev_t = nil
					slot.prev_nt = nil
					slot.prev_no = nil
				end
				BP._myst_hc_depth = d - 1
			end
			BP._scav_hc_pre = function(self, unit, ctx, command_name, data)
				if not unit or not Unit.alive(unit) then
					return nil
				end

				local gs = game_state()

				if command_name == "do_heal" then
					if type(data) == "number" and data > 0 and get_perk(unit, gs) == "perk_scavenger"
							and type(BP.get_scavenger_regen_mult) == "function" then
						return "data", data * BP.get_scavenger_regen_mult(unit, gs)
					end

					return nil
				end

				if command_name == "set_health_decay" then
					local hst = type(ctx) == "table" and type(ctx.state) == "table" and ctx.state or nil
					local raw_decay = (type(data) == "number" and data)
						or (hst and type(hst.health_info) == "table" and tonumber(hst.health_info.health_decay))
						or (type(ctx) == "table" and type(ctx.settings) == "table" and type(ctx.settings.health_info) == "table" and tonumber(ctx.settings.health_info.health_decay))
						or 0

					if raw_decay < 0 and get_perk(unit, gs) == "perk_scavenger"
							and type(BP.get_scavenger_regen_mult) == "function" then
						local scaled = raw_decay * BP.get_scavenger_regen_mult(unit, gs)

						if hst then
							hst._hb_bp_scav_decay_orig = raw_decay
							hst._hb_bp_scav_decay_applied = scaled
						end

						if type(BP.scav_regen_units) == "table" then
							BP.scav_regen_units[unit] = true
						end

						return "data", scaled
					elseif hst then
						-- 倒地掉血（>=0）或非拾荒者：清理缓存，绝不放大失血
						hst._hb_bp_scav_decay_orig = nil
						hst._hb_bp_scav_decay_applied = nil
					end
				end

				return nil
			end
			BP._scav_hc_active = function()
				return active() and type(BP.scav_active_units) == "table" and next(BP.scav_active_units) ~= nil
			end
			local bus = rawget(_G, "HellBoxBus")
			if type(bus) == "table" and type(bus.on_health_cmd) == "function" then
				bus.on_health_cmd("better_perks_myst", {
					order = 410,
					cmds = { do_damage = true, request_do_damage = true },
					active = active,
					pre = BP._myst_hc_pre,
					post = BP._myst_hc_post,
					need_finally = true,
				}, hc)
				bus.on_health_cmd("better_perks_scav_heal", {
					order = 415,
					cmds = { do_heal = true, set_health_decay = true },
					active = BP._scav_hc_active,
					pre = BP._scav_hc_pre,
				}, hc)
			else
				local orig_cm = hc.command_master
				hc.command_master = function(self, unit, ctx, command_name, data, a6)
					if not active() then
						return orig_cm(self, unit, ctx, command_name, data, a6)
					end
					if command_name == "do_heal" or command_name == "set_health_decay" then
						local act, nd = BP._scav_hc_pre(self, unit, ctx, command_name, data)
						if act == "data" then data = nd end
						return orig_cm(self, unit, ctx, command_name, data, a6)
					end
					if command_name ~= "do_damage" and command_name ~= "request_do_damage" then
						return orig_cm(self, unit, ctx, command_name, data, a6)
					end
					local act, nd, tok = BP._myst_hc_pre(self, unit, ctx, command_name, data)
					if act == "data" then data = nd end
					if tok == nil then
						return orig_cm(self, unit, ctx, command_name, data, a6)
					end
					local ok, r1, r2, r3 = pcall(orig_cm, self, unit, ctx, command_name, data, a6)
					BP._myst_hc_post(self, unit, ctx, command_name, data, a6, orig_cm, tok)
					if not ok then error(r1) end
					return r1, r2, r3
				end
			end
			hc._hb_bp_myst_dmg = true
		end

		if type(hc) == "table" and type(hc.filter_slave_command) == "function" and not rawget(hc, "_hb_bp_myst_fsc") then
			local orig_fsc = hc.filter_slave_command

			hc.filter_slave_command = function(self, unit, ctx, command_name, data, ...)
				if active() and command_name == "do_damage" and type(data) == "table" and type(BP.compute_outgoing_damage_mult) == "function" then
					local atk = data.attacker_unit or data.weapon_unit
					local own = data.owner_unit

					-- A/RX-34 轨道炮炮台处于阵地核心加成内时，客机侧同步反重甲判定
					if atk and Unit.alive(atk) and type(BP.is_fortress_railcannon_boosted) == "function"
							and BP.is_fortress_railcannon_boosted(atk) then
						data = shallow_copy(data)
						data.ignore_armor = true
						data.armorignore = true
					end

					local om = BP.compute_outgoing_damage_mult(unit, data)
					local ninja_hit = own and own ~= unit and is_ninja_smg_unit(atk) and BP.is_unit_mysterious_stealthed(own)

					if (type(om) == "number" and om ~= 1.0) or ninja_hit then
						local prev_t = BP._dmg_mult_target
						local prev_v = BP._dmg_mult_val
						local prev_nt = BP._ninja_hit_target
						local prev_no = BP._ninja_hit_owner

						if type(om) == "number" and om ~= 1.0 then
							BP._dmg_mult_target = unit
							BP._dmg_mult_val = om
						end

						if ninja_hit then
							BP._ninja_hit_target = unit
							BP._ninja_hit_owner = own
						end

						local ok, r1, r2, r3 = pcall(orig_fsc, self, unit, ctx, command_name, data, ...)

						BP._dmg_mult_target = prev_t
						BP._dmg_mult_val = prev_v
						BP._ninja_hit_target = prev_nt
						BP._ninja_hit_owner = prev_no

						if not ok then
							error(r1)
						end

						return r1, r2, r3
					end
				end

				return orig_fsc(self, unit, ctx, command_name, data, ...)
			end
			hc._hb_bp_myst_fsc = true
		end

		-- A2) 开枪即时破隐（保证首发射击在造成伤害前就进入 1.5s 破隐增伤窗口，同时兼容联机客机；消音「忍者」开枪不破隐）
		for _, cname in ipairs({ "FirearmComponent", "BeamweaponComponent", "FlameweaponComponent", "LauncherComponent" }) do
			local comp = rawget(_G, cname)

			if type(comp) == "table" and not rawget(comp, "_hb_bp_myst_fire") then
				if type(comp.command_master) == "function" then
					local orig_wcm = comp.command_master

					comp.command_master = function(self, wep, ctx, command_name, data, ...)
						if active() and not is_ninja_smg_unit(wep)
								and (command_name == "firing_single" or (command_name == "firing_auto" and data == true)) then
							local owner = weapon_owner_of(wep, ctx)

							if owner and BP.mysterious[owner] then
								BP.break_mysterious(owner, false, true)
							end
						end

						return orig_wcm(self, wep, ctx, command_name, data, ...)
					end
				end

				if type(comp.command_slave) == "function" then
					local orig_wcs = comp.command_slave

					comp.command_slave = function(self, wep, ctx, command_name, data, ...)
						if active() and not is_ninja_smg_unit(wep)
								and (command_name == "firing_single" or (command_name == "firing_auto" and data == true)) then
							local owner = weapon_owner_of(wep, ctx)

							if owner and BP.mysterious[owner] then
								BP.break_mysterious(owner, false, true)
							end
						end

						return orig_wcs(self, wep, ctx, command_name, data, ...)
					end
				end

				comp._hb_bp_myst_fire = true
			end
		end

		local arc_comp = rawget(_G, "ArcweaponComponent")

		if type(arc_comp) == "table" and not rawget(arc_comp, "_hb_bp_myst_fire") then
			if type(arc_comp.command_master) == "function" then
				local orig_acm = arc_comp.command_master

				arc_comp.command_master = function(self, wep, ctx, command_name, data, ...)
					local st = type(ctx) == "table" and ctx.state

					if active() and type(st) == "table" and st.type == "arcshotgun"
							and (command_name == "firing_single" or (command_name == "firing_auto" and data == true)) then
						local owner = weapon_owner_of(wep, ctx)

						if owner and BP.mysterious[owner] then
							BP.break_mysterious(owner, false, true)
						end
					end

					return orig_acm(self, wep, ctx, command_name, data, ...)
				end
			end

			if type(arc_comp.command_slave) == "function" then
				local orig_acs = arc_comp.command_slave

				arc_comp.command_slave = function(self, wep, ctx, command_name, data, ...)
					if active() and (command_name == "shotgun_blast" or command_name == "chain_hit") then
						local owner = weapon_owner_of(wep, ctx)

						if owner and BP.mysterious[owner] then
							BP.break_mysterious(owner, false, true)
						end
					end

					return orig_acs(self, wep, ctx, command_name, data, ...)
				end
			end

			arc_comp._hb_bp_myst_fire = true
		end

		-- A3) 丢出战备球即时破隐（仅真正抛出战备球时触发，输入战备码/取消投掷不破隐；兼容联机客机）
		local inv_comp = rawget(_G, "InventoryComponent")

		if type(inv_comp) == "table" and not rawget(inv_comp, "_hb_bp_myst_strat") then
			if type(inv_comp.command_master) == "function" then
				local orig_icm = inv_comp.command_master

				inv_comp.command_master = function(self, unit, ctx, command_name, data, ...)
					if active() and command_name == "throw_stratagem" and unit and BP.mysterious[unit] then
						BP.break_mysterious(unit, false, true)
					end

					return orig_icm(self, unit, ctx, command_name, data, ...)
				end
			end

			if type(inv_comp.rpc_stratagem_info) == "function" then
				local orig_rsi = inv_comp.rpc_stratagem_info

				BP.strat_rpc_cd = BP.strat_rpc_cd or setmetatable({}, { __mode = "k" }) -- unit -> { [slot_idx] = last_cd }

				inv_comp.rpc_stratagem_info = function(self, sender, unit, slot_idx, strat_id, upg, cd, ...)
					local num_cd = tonumber(cd)

					if unit and slot_idx ~= nil and num_cd then
						local slots = BP.strat_rpc_cd[unit]

						if not slots then
							slots = {}
							BP.strat_rpc_cd[unit] = slots
						end

						local prev_cd = slots[slot_idx]

						slots[slot_idx] = num_cd

						if active() and BP.mysterious[unit] and num_cd > 0
								and num_cd > (prev_cd or 0) + 0.5 then
							BP.break_mysterious(unit, false, true)
						end
					end

					return orig_rsi(self, sender, unit, slot_idx, strat_id, upg, cd, ...)
				end
			end

			inv_comp._hb_bp_myst_strat = true
		end

		-- A4) 扶人即时破隐（兼容联机客机 InteractableCharacterComponent.rpc_on_interact）
		local icc = rawget(_G, "InteractableCharacterComponent")

		if type(icc) == "table" and type(icc.rpc_on_interact) == "function" and not rawget(icc, "_hb_bp_myst_revive") then
			local orig_roi = icc.rpc_on_interact

			icc.rpc_on_interact = function(self, sender, target_unit, actor, interactor_unit, ...)
				if active() and interactor_unit and BP.mysterious[interactor_unit]
						and target_unit and Unit.alive(target_unit)
						and EntityAux.has_component(target_unit, "health") then
					local hst = EntityAux.state(target_unit, "health")

					if type(hst) == "table" and hst.is_downed and not hst.is_dead then
						BP.break_mysterious(interactor_unit, false, true)
					end
				end

				return orig_roi(self, sender, target_unit, actor, interactor_unit, ...)
			end
			icc._hb_bp_myst_revive = true
		end

		-- B) HUD 战备冷却栏旁绘制天赋状态小贴图（静默协议 / 阵地核心 / 拾荒者，统一 32×32 战备同款）
		local hud_cls = rawget(_G, "Hud")

		if type(hud_cls) ~= "table" or rawget(hud_cls, "_hb_bp_myst_hud") then
			return
		end

		if type(hud_cls.draw_hud) == "function" then
			local orig_dh = hud_cls.draw_hud

			hud_cls.draw_hud = function(self, dt, avatar_unit, arg3, slot_idx, ...)
				local hinfo = type(self.hud_info) == "table" and self.hud_info[slot_idx]

				if type(hinfo) == "table" then
					hinfo._hb_avatar_unit = avatar_unit
				end

				return orig_dh(self, dt, avatar_unit, arg3, slot_idx, ...)
			end
		end

		local function lookup_replay_perk_entry(unit, gs)
			local np = rawget(_G, "HellBoxNetPlayState")
			local hs = type(np) == "table" and np.active == true and np.hb_state

			if type(hs) ~= "table" or type(hs.perks) ~= "table" then
				return nil
			end

			local slot_n, peer_s = nil, nil

			if type(gs) == "table" and type(gs.players) == "table" then
				for _, p in pairs(gs.players) do
					local go = type(p) == "table" and p.player_go or nil
					local ok_a, av = pcall(BP._go_avatar, go)

					if ok_a and av == unit then
						local ok_i, si = pcall(BP._go_index, go)
						local ok_o, po = pcall(BP._go_owner, go)

						if ok_i and tonumber(si) then
							slot_n = tonumber(si)
						end

						if ok_o and po ~= nil then
							peer_s = tostring(po)
						end

						break
					end
				end
			end

			for _, entry in ipairs(hs.perks) do
				if type(entry) == "table" then
					if (slot_n and entry.slot == slot_n)
							or (peer_s and (entry.mapped_peer == peer_s or entry.peer_id == peer_s)) then
						return entry
					end
				end
			end

			return nil
		end

		if type(hud_cls.draw_stratagem_cooldown_list) == "function" then
			local orig_dcl = hud_cls.draw_stratagem_cooldown_list

			BP._draw_perk_hud_badge = function(self, hud_player, y_height, inv_state, is_live, is_rep)
				local unit = hud_player._hb_avatar_unit

						if not unit or not Unit.alive(unit) then
							return
						end

						local gs = game_state()
						local rep_entry = is_rep and lookup_replay_perk_entry(unit, gs) or nil
						local rec = is_live and BP.mysterious[unit] or nil
						local pk = (rep_entry and type(rep_entry.perk) == "string" and rep_entry.perk ~= "" and rep_entry.perk)
							or (rec and "perk_mysterious")
							or get_perk(unit, gs)

						if pk ~= "perk_mysterious" and pk ~= "perk_fortress_core" and pk ~= "perk_scavenger" then
							return
						end

						if is_rep and pk == "perk_mysterious" and type(rep_entry) == "table" then
							local pf = tonumber(rep_entry.pflags) or 0
							rec = {
								stealthed = (pf % 2) >= 1,
								ambush_t = (math.floor(pf / 4) % 2) >= 1 and 1.0 or 0,
								near_enemy_t = (math.floor(pf / 8) % 2) >= 1 and 1.0 or 0,
								exposed_flash = (math.floor(pf / 16) % 2) >= 1 and 1.0 or 0,
								cd = (tonumber(rep_entry.val_a) or 0) / 10.0,
								ninja_dmg_t = (tonumber(rep_entry.val_b) or 0) / 10.0,
							}
						end

						-- 计算战备冷却栏已经画了几个图标，紧贴其右侧排布
						local used_slots = 0

						if type(inv_state) == "table" and type(inv_state.stratagems) == "table" then
							for _, s in ipairs(inv_state.stratagems) do
								if type(s) == "table" and (tonumber(s.cooldown_timer) or 0) > 0
										and type(s.loadout_info) == "table" and (tonumber(s.loadout_info.cooldown_time) or 0) > 0
										and (not s.uses_left or s.uses_left > 0) then
									used_slots = used_slots + 1
								end
							end
						end

						local hs = rawget(_G, "HudSettings")
						local sc_info = hs and hs.settings and hs.settings.player_hud and hs.settings.player_hud.stratagem_cooldown_info
						local start_pos = sc_info and sc_info.start_position and Vector3Aux.unbox(sc_info.start_position) or Vector3(8, 8, 5)
						local icon_sz = sc_info and sc_info.stratagem_icon and sc_info.stratagem_icon.size and Vector2Aux.unbox(sc_info.stratagem_icon.size) or Vector2(32, 32)
						local spacing = (sc_info and tonumber(sc_info.spacing)) or 4
						local gui = self.hd_gui
						local px = start_pos.x + used_slots * (icon_sz.x + spacing)
						local py = (tonumber(y_height) or 0) + start_pos.y
						local pz = (start_pos.z or 5) + 1

						local function draw_centered_text(txt, font_name, ty_off, txt_col)
							local prev_font = gui.current_font

							if type(gui.set_current_font) == "function" then
								pcall(gui.set_current_font, gui, font_name)
							end

							local tx = px + icon_sz.x * 0.5 - #txt * 4
							local ty = py + ty_off

							if self.gui_metrics_cacher and type(self.gui_metrics_cacher.get_text_extents) == "function" then
								local okm, _, _, tw = pcall(self.gui_metrics_cacher.get_text_extents, self.gui_metrics_cacher, gui, txt)

								if okm and type(tw) == "number" and gui.ui_scale and gui.ui_scale > 0 then
									tx = px + icon_sz.x * 0.5 - (tw / gui.ui_scale) * 0.5
								end
							end

							gui:text(txt, Vector3(tx, ty, pz + 2.5), txt_col, nil)

							if prev_font and gui.current_font ~= prev_font then
								gui.current_font = prev_font
							end
						end

						if pk == "perk_mysterious" and rec then
							local icon_name = "stratagem_artillery_smoke"

							if rec.stealthed then
								-- 隐身生效中：青色高亮描边 + 亮图标（2 米内被持续侦测或忍者 5s 造伤临近 3s 上限时预警描边）
								local nd = tonumber(rec.ninja_dmg_t) or 0
								local stealth_border = ((rec.near_enemy_t and rec.near_enemy_t > 0) or nd >= 2.0)
									and Color(230, 255, 130, 50)
									or (nd > 0 and Color(225, 255, 210, 80) or Color(210, 75, 220, 245))

								gui:rect(Vector3(px - 2, py - 2, pz), Vector2(icon_sz.x + 4, icon_sz.y + 4), stealth_border)
								gui:rect(Vector3(px, py, pz + 0.5), icon_sz, Color(190, 12, 30, 42))
								gui:image(icon_name, Vector3(px, py, pz + 1), icon_sz, Color(255, 130, 240, 255))
							else
								-- 读秒冷却中：战备同款暗底 + 自下而上填充 + 居中倒计时秒数（破隐前 1.5s 增伤期金色高亮描边）
								local ratio = math.max(0, math.min(1, (tonumber(rec.cd) or MYST_CD) / MYST_CD))
								local fill_h = (1 - ratio) * icon_sz.y
								local border_col = (rec.ambush_t and rec.ambush_t > 0)
									and Color(245, 255, 200, 60)
									or ((rec.exposed_flash and rec.exposed_flash > 0)
										and Color(230, 235, 70, 70)
										or Color(160, 40, 50, 62))

								gui:rect(Vector3(px - 1, py - 1, pz), Vector2(icon_sz.x + 2, icon_sz.y + 2), border_col)
								gui:image(icon_name, Vector3(px, py, pz + 1), icon_sz, Color(115, 110, 115, 125))

								if fill_h > 0.5 then
									gui:image(icon_name, Vector3(px, py, pz + 1.5), Vector2(icon_sz.x, fill_h), Color(210, 140, 215, 255), Vector2(0, ratio), Vector2(1, 1))
								end

								local sec = math.max(1, math.ceil(rec.cd or MYST_CD))
								local txt_col = (rec.exposed_flash and rec.exposed_flash > 0)
									and Color(255, 255, 140, 140)
									or Color(255, 255, 255, 255)

								draw_centered_text(tostring(sec), "body_large", 8, txt_col)
							end
						elseif pk == "perk_fortress_core" then
							local in_z = false
							if is_rep and type(rep_entry) == "table" then
								local pf = tonumber(rep_entry.pflags) or 0
								in_z = (math.floor(pf / 2) % 2) >= 1
							else
								local fp = BP.fortress_player and BP.fortress_player[unit]
								in_z = type(fp) == "table" and fp.in_zone == true
							end
							local border_col = in_z and Color(235, 85, 235, 110) or Color(215, 225, 75, 75)
							local bg_col = in_z and Color(185, 14, 40, 20) or Color(185, 42, 14, 14)
							local img_col = in_z and Color(225, 130, 255, 155) or Color(125, 175, 100, 100)
							local txt_col = in_z and Color(255, 165, 255, 175) or Color(255, 255, 145, 145)

							gui:rect(Vector3(px - 2, py - 2, pz), Vector2(icon_sz.x + 4, icon_sz.y + 4), border_col)
							gui:rect(Vector3(px, py, pz + 0.5), icon_sz, bg_col)
							gui:image("stratagem_turret", Vector3(px, py, pz + 1), icon_sz, img_col)
							draw_centered_text(in_z and "+5" or "-10", "body", 9, txt_col)
						elseif pk == "perk_scavenger" then
							local pct
							if is_rep and type(rep_entry) == "table" and (tonumber(rep_entry.val_a) or 0) > 0 then
								pct = math.floor(tonumber(rep_entry.val_a) + 0.5)
							else
								local mult = (type(BP.get_scavenger_mult) == "function") and BP.get_scavenger_mult(unit, gs) or 0.85
								pct = math.floor(mult * 100 + 0.5)
							end
							local boosted = pct >= 100
							local border_col = boosted and Color(235, 255, 210, 75) or Color(190, 165, 140, 95)
							local bg_col = boosted and Color(185, 38, 30, 10) or Color(175, 26, 24, 22)
							local img_col = boosted and Color(215, 255, 225, 120) or Color(125, 175, 160, 135)
							local txt_col = boosted and Color(255, 255, 235, 120) or Color(255, 230, 200, 160)

							gui:rect(Vector3(px - 2, py - 2, pz), Vector2(icon_sz.x + 4, icon_sz.y + 4), border_col)
							gui:rect(Vector3(px, py, pz + 0.5), icon_sz, bg_col)
							gui:image("stratagem_uav", Vector3(px, py, pz + 1), icon_sz, img_col)
							draw_centered_text(tostring(pct) .. "%", "body", 9, txt_col)
						end
			end

			hud_cls.draw_stratagem_cooldown_list = function(self, hud_player, hud_w, y_height, inv_state, char_state, is_local, is_first, a8)
				local is_live = active()
				local is_rep = (not is_live) and replay_visual_active()
				if not is_live and not is_rep then
					return orig_dcl(self, hud_player, hud_w, y_height, inv_state, char_state, is_local, is_first, a8)
				end
				local r1, r2, r3 = orig_dcl(self, hud_player, hud_w, y_height, inv_state, char_state, is_local, is_first, a8)
				if type(hud_player) == "table" and self.hd_gui then
					pcall(BP._draw_perk_hud_badge, self, hud_player, y_height, inv_state, is_live, is_rep)
				end
				return r1, r2, r3
			end
		end

		hud_cls._hb_bp_myst_hud = true
	end

	-- 导出单个潜兵的 better_perks 实时状态快照（供 netrec.lua 写入 REC.HB_STATE）
	function BP.export_replay_perk_state(unit, state)
		if not active() or not unit or not Unit.alive(unit) then
			return nil
		end

		local pk = get_perk(unit, state)

		if type(pk) ~= "string" or pk == "" then
			return nil
		end

		local pflags = 0
		local val_a = 0
		local val_b = 0

		if pk == "perk_mysterious" then
			local rec = BP.mysterious and BP.mysterious[unit]

			if type(rec) == "table" then
				if rec.stealthed then pflags = pflags + 1 end
				if (tonumber(rec.ambush_t) or 0) > 0 then pflags = pflags + 4 end
				if (tonumber(rec.near_enemy_t) or 0) > 0 then pflags = pflags + 8 end
				if (tonumber(rec.exposed_flash) or 0) > 0 then pflags = pflags + 16 end
				val_a = math.max(0, math.min(60000, math.floor((tonumber(rec.cd) or 0) * 10 + 0.5)))
				val_b = math.max(0, math.min(60000, math.floor((tonumber(rec.ninja_dmg_t) or 0) * 10 + 0.5)))
			end
		elseif pk == "perk_fortress_core" then
			local fp = BP.fortress_player and BP.fortress_player[unit]

			if type(fp) == "table" and fp.in_zone == true then
				pflags = pflags + 2
			end
		elseif pk == "perk_scavenger" then
			local mult = (type(BP.get_scavenger_mult) == "function") and BP.get_scavenger_mult(unit, state) or 0.85

			val_a = math.max(0, math.min(60000, math.floor((tonumber(mult) or 0.85) * 100 + 0.5)))
		end

		return {
			perk = pk,
			pflags = pflags,
			val_a = val_a,
			val_b = val_b,
		}
	end

	-- ----------------------------------------------------------------------
	-- 8/9/10. 阵地核心（perk_fortress_core）、拾荒者（perk_scavenger）、轨道火力权限（perk_orbital_authority）
	-- ----------------------------------------------------------------------
	do
		local FORTRESS_RADIUS = 30.0
		local FORTRESS_RADIUS2 = FORTRESS_RADIUS * FORTRESS_RADIUS

		-- 阵地核心无限次数的全部 5 种防御塔类绿色战备（全部自带 180s / Mk3 120s 原版冷却；严禁包含地雷/铁丝网/信标/无人机/烟雾与红蓝载具战备）
		local FORTRESS_TURRET_STRATAGEMS = {
			stratagem_turret = true,                 -- A/MG-11 转管机枪炮台
			stratagem_turret_railcannon = true,      -- A/RX-34 轨道炮炮台
			stratagem_turret_grenadelauncher = true, -- A/GL-8 发射器炮台
			stratagem_tesla_tower = true,            -- A/AC-6 特斯拉塔
			stratagem_mannable_turret = true,        -- AT-47 反坦克炮台
		}
		BP.FORTRESS_TURRET_STRATAGEMS = FORTRESS_TURRET_STRATAGEMS

		-- 机动车驾驶证翻倍次数的全部 7 种载具与机甲战备（原版均为 num_uses = 1, cooldown_time = 0）
		-- 翻倍后为 2 辆；同时为原版 0 冷却载具补加防连拍冷却（机甲/装甲车 180s 对标绿色主力炮台，轻型摩托 90s 对标无人机/无限蓝战备）
		local DRIVER_VEHICLE_STRATAGEMS = {
			stratagem_exosuit = 180,        -- EXO-44 践踏者机甲
			stratagem_exosuit_2 = 180,      -- EXO-48 黑曜石机甲
			stratagem_exosuit_3 = 180,      -- EXO-51 伐木工机甲
			stratagem_bike = 90,            -- MC-109 铁锤摩托车
			stratagem_tankdestroyer = 180,  -- TD-110 堡垒坦克歼击车
			stratagem_apc = 180,            -- M5 装甲运兵车
			stratagem_apc_cannon = 180,     -- M5-32 浩劫装甲车
		}
		BP.DRIVER_VEHICLE_STRATAGEMS = DRIVER_VEHICLE_STRATAGEMS

		BP.green_units = BP.green_units or {} -- green_unit -> { owner = unit, owner_go = go, is_turret = bool, is_strat_mine = bool, in_range = bool }
		BP.red_units = BP.red_units or {} -- red_unit -> owner_unit (or true)
		BP.weapon_proj_units = BP.weapon_proj_units or {} -- handheld launcher projectile unit -> true
		BP.fortress_player = BP.fortress_player or {} -- player_unit -> { in_zone = bool }
		BP.fortress_inf_units = BP.fortress_inf_units or {} -- player_unit -> true（已为该潜兵套用阵地核心有限绿战备次数×2）
		BP.driver_2x_units = BP.driver_2x_units or {} -- player_unit -> true（已为该潜兵套用机动车驾驶证载具次数×2）
		BP.scav_cd_units = BP.scav_cd_units or {} -- player_unit -> true（已为该潜兵套用拾荒者战备冷却倍率）
		BP.scav_regen_units = BP.scav_regen_units or {} -- player_unit -> true（已为该潜兵套用拾荒者回血速度倍率）
		BP.scav_active_units = BP.scav_active_units or {} -- player_unit -> true（当前装备拾荒者的存活潜兵，供 HellBoxBus 血量总线 O(1) 判定）
		BP.rm_holster_timers = BP.rm_holster_timers or {} -- weapon_unit -> elapsed_sec（装填大师脱手 5s 自动换弹计时）
		BP._rm_holster_seen = BP._rm_holster_seen or {}
		BP.RM_HOLSTER_RELOAD_SEC = 5.0
		BP.turret_range_saved = BP.turret_range_saved or {} -- turret_unit -> { kind, base_check_r, base_wep_r, base_tesla_r, last_mult, inst_ti, inst_wi }
		BP.turret_proj_owner_turret = BP.turret_proj_owner_turret or {} -- proj_unit -> turret_unit
		BP.turret_child_to_parent = BP.turret_child_to_parent or {} -- child_weapon_unit -> turret_unit
		BP.mover_scale_saved = BP.mover_scale_saved or {} -- player_unit -> true
		BP.recent_uav_owners = BP.recent_uav_owners or {} -- { { owner = unit, t = sec } }
		BP.match_samples = BP.match_samples or 0

		local function resolve_strat_def(entry)
			if type(entry) ~= "table" then
				return nil
			end

			local def = entry.loadout_info

			if type(def) == "table" and type(def.name) == "string" then
				return def
			end

			local ls = rawget(_G, "LoadoutSettings")

			if type(ls) == "table" and type(ls.stratagems) == "table" and entry.id ~= nil then
				local base = ls.stratagems[entry.id]

				if type(base) == "table" then
					if type(ls.get_upgraded_stratagem) == "function" then
						local ok_u, upg = pcall(ls.get_upgraded_stratagem, entry.id, entry.upgrade_value or 0)

						if ok_u and type(upg) == "table" then
							return upg
						end
					end

					return base
				end
			end

			return type(def) == "table" and def or nil
		end

		local function is_fortress_green_finite_stratagem(entry)
			local orig_li = type(entry) == "table" and entry._hb_fc_orig_li or nil
			local def = (type(orig_li) == "table" and orig_li) or resolve_strat_def(entry)

			if type(def) ~= "table" or def.stratagem_type ~= "defensive" then
				return false, nil
			end

			if def._hb_fc_2x == true then
				local base_u = tonumber(def._hb_fc_base_uses) or (type(def.num_uses) == "number" and math.floor(def.num_uses * 0.5 + 0.5)) or nil

				return (type(base_u) == "number" and base_u > 0), def, base_u
			end

			local base_u = tonumber(def.num_uses)

			if type(base_u) ~= "number" or base_u <= 0 then
				return false, nil
			end

			return true, def, base_u
		end

		local function make_fortress_2x_info(def, base_uses)
			local copy = shallow_copy(def)
			local doubled = math.max(1, math.floor(base_uses * 2 + 0.5))

			copy.num_uses = doubled
			copy._hb_fc_2x = true
			copy._hb_fc_base_uses = base_uses

			return copy
		end

		local function set_slot_uses(inv_comp, slot, is_master, val)
			if is_master and type(inv_comp) == "table" and type(inv_comp.set_protected) == "function" then
				pcall(inv_comp.set_protected, inv_comp, slot, "uses_left", val)
			else
				slot.uses_left = val
			end
		end

		local function patch_fortress_slots(slots, inv_comp, is_master, master_slots)
			if type(slots) ~= "table" then
				return false
			end

			local changed = false

			for idx, entry in ipairs(slots) do
				local ok_fc, live_def, base_uses = is_fortress_green_finite_stratagem(entry)

				if type(entry) == "table" and ok_fc and type(live_def) == "table" and type(base_uses) == "number" then
					if not entry._hb_fc_patched then
						entry._hb_fc_patched = true

						if type(entry.loadout_info) == "table" and entry.loadout_info._hb_fc_2x ~= true then
							entry._hb_fc_orig_li = entry.loadout_info
						else
							entry._hb_fc_orig_li = live_def
						end

						entry._hb_fc_orig_max = base_uses
						entry._hb_fc_bonus = base_uses

						if is_master then
							local cur = tonumber(entry.uses_left) or base_uses

							set_slot_uses(inv_comp, entry, true, cur + base_uses)
							changed = true
						elseif type(master_slots) == "table" and type(master_slots[idx]) == "table" and type(master_slots[idx].uses_left) == "number" then
							set_slot_uses(inv_comp, entry, false, master_slots[idx].uses_left)
							changed = true
						end
					elseif not is_master and type(master_slots) == "table" and type(master_slots[idx]) == "table" then
						if type(master_slots[idx].uses_left) == "number" and entry.uses_left ~= master_slots[idx].uses_left then
							set_slot_uses(inv_comp, entry, false, master_slots[idx].uses_left)
							changed = true
						end

						if type(master_slots[idx].cooldown_timer) == "number"
								and math.abs((tonumber(entry.cooldown_timer) or 0) - master_slots[idx].cooldown_timer) > 0.5 then
							entry.cooldown_timer = master_slots[idx].cooldown_timer
							changed = true
						end
					end

					local orig_ref = entry._hb_fc_orig_li or live_def

					if type(entry.loadout_info) ~= "table" or entry.loadout_info._hb_fc_2x ~= true then
						entry.loadout_info = make_fortress_2x_info(orig_ref, base_uses)
						changed = true
					elseif type(orig_ref) == "table" and entry.loadout_info.cooldown_time ~= orig_ref.cooldown_time then
						entry.loadout_info.cooldown_time = orig_ref.cooldown_time
					end
				end
			end

			return changed
		end

		local function restore_fortress_slots(slots, inv_comp, is_master, master_slots)
			if type(slots) ~= "table" then
				return false
			end

			local changed = false

			for idx, entry in ipairs(slots) do
				if type(entry) == "table" and entry._hb_fc_patched then
					if type(entry._hb_fc_orig_li) == "table" and entry._hb_fc_orig_li._hb_fc_2x ~= true then
						entry.loadout_info = entry._hb_fc_orig_li
					elseif type(entry.loadout_info) == "table" and entry.loadout_info._hb_fc_2x == true then
						local ls = rawget(_G, "LoadoutSettings")

						if type(ls) == "table" and type(ls.get_upgraded_stratagem) == "function" and entry.id ~= nil then
							local ok_u, upg = pcall(ls.get_upgraded_stratagem, entry.id, entry.upgrade_value or 0)

							if ok_u and type(upg) == "table" then
								entry.loadout_info = upg
							end
						end
					end

					local orig_max = tonumber(entry._hb_fc_orig_max)
					local bonus = tonumber(entry._hb_fc_bonus) or orig_max or 0

					if is_master and orig_max and type(entry.uses_left) == "number" then
						local restored = math.max(0, math.min(orig_max, entry.uses_left - bonus))

						set_slot_uses(inv_comp, entry, true, restored)
					elseif not is_master and type(master_slots) == "table" and type(master_slots[idx]) == "table"
							and type(master_slots[idx].uses_left) == "number" then
						set_slot_uses(inv_comp, entry, false, master_slots[idx].uses_left)
					end

					entry._hb_fc_patched = nil
					entry._hb_fc_orig_li = nil
					entry._hb_fc_orig_max = nil
					entry._hb_fc_bonus = nil
					changed = true
				end
			end

			return changed
		end

		function BP.apply_fortress_unlimited_turrets(unit, state, inv_comp)
			if not active() or not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
				return false
			end

			local st = state or game_state()

			if not inv_comp and type(st) == "table" and type(st.entity_manager) == "table" and type(st.entity_manager.components) == "table" then
				inv_comp = st.entity_manager.components.inventory
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory"))
				or (EntityAux.owned and EntityAux.owned(unit))
			local m_inv = has_master and EntityAux.state_master(unit, "inventory") or nil
			local s_inv = EntityAux.state(unit, "inventory")
			local m_slots = type(m_inv) == "table" and m_inv.stratagems or nil
			local changed = false

			if type(m_slots) == "table" then
				if patch_fortress_slots(m_slots, inv_comp, true, nil) then
					m_inv.dirty = true
					changed = true
				end
			end

			if type(s_inv) == "table" and s_inv ~= m_inv and type(s_inv.stratagems) == "table" then
				if patch_fortress_slots(s_inv.stratagems, inv_comp, false, m_slots) then
					changed = true
				end
			end

			BP.fortress_inf_units[unit] = true

			if changed and type(st) == "table" and type(st.hud) == "table" and type(st.hud.destroy_all_gui_objects) == "function" then
				pcall(st.hud.destroy_all_gui_objects, st.hud)
			end

			return changed
		end

		function BP.restore_fortress_unlimited_turrets(unit, state, inv_comp)
			if not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
				BP.fortress_inf_units[unit] = nil

				return false
			end

			-- 2026-12-16 闪退/吞次数修复：原版 StateGame 死亡时会令 player.stratagems 直接共享引用阵亡尸体的 inv.stratagems，
			-- 尸体在地上未腐烂前仍满足 Unit.alive(unit)==true；绝不可对已阵亡潜兵扣减 bonus，否则复活继承时剩余次数被吞！
			if EntityAux.has_component(unit, "health") then
				local hst = EntityAux.state(unit, "health")

				if type(hst) == "table" and hst.is_dead then
					BP.fortress_inf_units[unit] = nil

					return false
				end
			end

			local st = state or game_state()

			if not inv_comp and type(st) == "table" and type(st.entity_manager) == "table" and type(st.entity_manager.components) == "table" then
				inv_comp = st.entity_manager.components.inventory
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory"))
				or (EntityAux.owned and EntityAux.owned(unit))
			local m_inv = has_master and EntityAux.state_master(unit, "inventory") or nil
			local s_inv = EntityAux.state(unit, "inventory")
			local m_slots = type(m_inv) == "table" and m_inv.stratagems or nil
			local changed = false

			if type(m_slots) == "table" then
				if restore_fortress_slots(m_slots, inv_comp, true, nil) then
					m_inv.dirty = true
					changed = true
				end
			end

			if type(s_inv) == "table" and s_inv ~= m_inv and type(s_inv.stratagems) == "table" then
				if restore_fortress_slots(s_inv.stratagems, inv_comp, false, m_slots) then
					changed = true
				end
			end

			BP.fortress_inf_units[unit] = nil

			if changed and type(st) == "table" and type(st.hud) == "table" and type(st.hud.destroy_all_gui_objects) == "function" then
				pcall(st.hud.destroy_all_gui_objects, st.hud)
			end

			return changed
		end

		-- 机动车驾驶证：将全部 7 种载具/机甲战备的使用次数翻倍（如 1 辆 -> 2 辆），主从双端与 HUD 同步，关闭时无损还原
		local function is_driver_vehicle_finite_stratagem(entry)
			local orig_li = type(entry) == "table" and entry._hb_dl_orig_li or nil
			local def = (type(orig_li) == "table" and orig_li) or resolve_strat_def(entry)

			if type(def) ~= "table" or not DRIVER_VEHICLE_STRATAGEMS[def.name] then
				return false, nil
			end

			if def._hb_dl_2x == true then
				local base_u = tonumber(def._hb_dl_base_uses) or (type(def.num_uses) == "number" and math.floor(def.num_uses * 0.5 + 0.5)) or nil

				return (type(base_u) == "number" and base_u > 0), def, base_u
			end

			local base_u = tonumber(def.num_uses)

			if type(base_u) ~= "number" or base_u <= 0 then
				return false, nil
			end

			return true, def, base_u
		end

		local function patch_driver_vehicle_slots(slots, inv_comp, is_master, master_slots)
			if type(slots) ~= "table" then
				return false
			end

			local changed = false

			for idx, entry in ipairs(slots) do
				local ok_dl, live_def, base_uses = is_driver_vehicle_finite_stratagem(entry)

				if type(entry) == "table" and ok_dl and type(live_def) == "table" and type(base_uses) == "number" then
					if not entry._hb_dl_patched then
						entry._hb_dl_patched = true

						if type(entry.loadout_info) == "table" and entry.loadout_info._hb_dl_2x ~= true then
							entry._hb_dl_orig_li = entry.loadout_info
						else
							entry._hb_dl_orig_li = live_def
						end

						entry._hb_dl_orig_max = base_uses
						entry._hb_dl_bonus = base_uses

						if is_master then
							local cur = tonumber(entry.uses_left) or base_uses

							set_slot_uses(inv_comp, entry, true, cur + base_uses)
							changed = true
						elseif type(master_slots) == "table" and type(master_slots[idx]) == "table" and type(master_slots[idx].uses_left) == "number" then
							set_slot_uses(inv_comp, entry, false, master_slots[idx].uses_left)
							changed = true
						end
					elseif not is_master and type(master_slots) == "table" and type(master_slots[idx]) == "table" then
						if type(master_slots[idx].uses_left) == "number" and entry.uses_left ~= master_slots[idx].uses_left then
							set_slot_uses(inv_comp, entry, false, master_slots[idx].uses_left)
							changed = true
						end

						if type(master_slots[idx].cooldown_timer) == "number"
								and math.abs((tonumber(entry.cooldown_timer) or 0) - master_slots[idx].cooldown_timer) > 0.5 then
							entry.cooldown_timer = master_slots[idx].cooldown_timer
							changed = true
						end
					end

					local orig_ref = entry._hb_dl_orig_li or live_def

					if type(entry.loadout_info) ~= "table" or entry.loadout_info._hb_dl_2x ~= true then
						local copy = shallow_copy(orig_ref)

						copy.num_uses = math.max(1, math.floor(base_uses * 2 + 0.5))
						local dl_cd = DRIVER_VEHICLE_STRATAGEMS[live_def.name]

						if type(dl_cd) == "number" and dl_cd > 0 and (tonumber(copy.cooldown_time) or 0) <= 0 then
							copy.cooldown_time = dl_cd
						end

						copy._hb_dl_2x = true
						copy._hb_dl_base_uses = base_uses
						entry.loadout_info = copy
						changed = true
					end
				end
			end

			return changed
		end

		local function restore_driver_vehicle_slots(slots, inv_comp, is_master, master_slots)
			if type(slots) ~= "table" then
				return false
			end

			local changed = false

			for idx, entry in ipairs(slots) do
				if type(entry) == "table" and entry._hb_dl_patched then
					if type(entry._hb_dl_orig_li) == "table" and entry._hb_dl_orig_li._hb_dl_2x ~= true then
						entry.loadout_info = entry._hb_dl_orig_li
					elseif type(entry.loadout_info) == "table" and entry.loadout_info._hb_dl_2x == true then
						local ls = rawget(_G, "LoadoutSettings")

						if type(ls) == "table" and type(ls.get_upgraded_stratagem) == "function" and entry.id ~= nil then
							local ok_u, upg = pcall(ls.get_upgraded_stratagem, entry.id, entry.upgrade_value or 0)

							if ok_u and type(upg) == "table" then
								entry.loadout_info = upg
							end
						end
					end

					local orig_max = tonumber(entry._hb_dl_orig_max)
					local bonus = tonumber(entry._hb_dl_bonus) or orig_max or 0

					if is_master and orig_max and type(entry.uses_left) == "number" then
						local restored = math.max(0, math.min(orig_max, entry.uses_left - bonus))

						set_slot_uses(inv_comp, entry, true, restored)
					elseif not is_master and type(master_slots) == "table" and type(master_slots[idx]) == "table"
							and type(master_slots[idx].uses_left) == "number" then
						set_slot_uses(inv_comp, entry, false, master_slots[idx].uses_left)
					end

					entry._hb_dl_patched = nil
					entry._hb_dl_orig_li = nil
					entry._hb_dl_orig_max = nil
					entry._hb_dl_bonus = nil
					changed = true
				end
			end

			return changed
		end

		function BP.apply_driver_vehicle_2x(unit, state, inv_comp)
			if not active() or not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
				return false
			end

			local st = state or game_state()

			if not inv_comp and type(st) == "table" and type(st.entity_manager) == "table" and type(st.entity_manager.components) == "table" then
				inv_comp = st.entity_manager.components.inventory
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory"))
				or (EntityAux.owned and EntityAux.owned(unit))
			local m_inv = has_master and EntityAux.state_master(unit, "inventory") or nil
			local s_inv = EntityAux.state(unit, "inventory")
			local m_slots = type(m_inv) == "table" and m_inv.stratagems or nil
			local changed = false

			if type(m_slots) == "table" then
				if patch_driver_vehicle_slots(m_slots, inv_comp, true, nil) then
					m_inv.dirty = true
					changed = true
				end
			end

			if type(s_inv) == "table" and s_inv ~= m_inv and type(s_inv.stratagems) == "table" then
				if patch_driver_vehicle_slots(s_inv.stratagems, inv_comp, false, m_slots) then
					changed = true
				end
			end

			BP.driver_2x_units[unit] = true

			if changed and type(st) == "table" and type(st.hud) == "table" and type(st.hud.destroy_all_gui_objects) == "function" then
				pcall(st.hud.destroy_all_gui_objects, st.hud)
			end

			return changed
		end

		function BP.restore_driver_vehicle_2x(unit, state, inv_comp)
			if not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
				BP.driver_2x_units[unit] = nil

				return false
			end

			-- 2026-12-16 吞次数修复：同阵地核心，绝不可对已阵亡尸体扣减 bonus（其 inv.stratagems 被原版 player.stratagems 共享引用）
			if EntityAux.has_component(unit, "health") then
				local hst = EntityAux.state(unit, "health")

				if type(hst) == "table" and hst.is_dead then
					BP.driver_2x_units[unit] = nil

					return false
				end
			end

			local st = state or game_state()

			if not inv_comp and type(st) == "table" and type(st.entity_manager) == "table" and type(st.entity_manager.components) == "table" then
				inv_comp = st.entity_manager.components.inventory
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory"))
				or (EntityAux.owned and EntityAux.owned(unit))
			local m_inv = has_master and EntityAux.state_master(unit, "inventory") or nil
			local s_inv = EntityAux.state(unit, "inventory")
			local m_slots = type(m_inv) == "table" and m_inv.stratagems or nil
			local changed = false

			if type(m_slots) == "table" then
				if restore_driver_vehicle_slots(m_slots, inv_comp, true, nil) then
					m_inv.dirty = true
					changed = true
				end
			end

			if type(s_inv) == "table" and s_inv ~= m_inv and type(s_inv.stratagems) == "table" then
				if restore_driver_vehicle_slots(s_inv.stratagems, inv_comp, false, m_slots) then
					changed = true
				end
			end

			BP.driver_2x_units[unit] = nil

			if changed and type(st) == "table" and type(st.hud) == "table" and type(st.hud.destroy_all_gui_objects) == "function" then
				pcall(st.hud.destroy_all_gui_objects, st.hud)
			end

			return changed
		end

		function BP.is_fortress_railcannon_boosted(tunit)
			if not tunit or not Unit.alive(tunit) then
				return false
			end

			local ginfo = BP.green_units[tunit]

			if type(ginfo) ~= "table" or not ginfo.in_range or not ginfo.owner or not Unit.alive(ginfo.owner) then
				return false
			end

			if unit_path_of(tunit):find("hellpod_railcannon_turret") == nil then
				return false
			end

			return get_perk(ginfo.owner, game_state()) == "perk_fortress_core"
		end

		local function safe_state(u, comp)
			if not u or not Unit.alive(u) then
				return nil
			end

			if EntityAux.has_component_master and EntityAux.has_component_master(u, comp) then
				local ok, st = pcall(EntityAux.state_master, u, comp)

				if ok and type(st) == "table" then
					return st
				end
			end

			if EntityAux.has_component(u, comp) then
				local ok, st = pcall(EntityAux.state, u, comp)

				if ok and type(st) == "table" then
					return st
				end
			end

			return nil
		end

		local function safe_unit_pos(u)
			if not u or not Unit.alive(u) then
				return nil
			end

			local okp, pos = pcall(Unit.world_position, u, 0)

			if okp and pos and (pos.x ~= 0 or pos.y ~= 0 or pos.z ~= 0) then
				return pos
			end

			for _, cname in ipairs({ "mine", "minedrop", "static_position", "spawn_area_effect" }) do
				local st = safe_state(u, cname)

				if type(st) == "table" and type(st.position) == "table" and type(st.position.x) == "number" then
					local okb, upos = pcall(Vector3Aux.unbox, st.position)

					if okb and upos and (upos.x ~= 0 or upos.y ~= 0 or upos.z ~= 0) then
						return upos
					end
				end
			end

			return okp and pos or nil
		end

		local function find_player_go_for_avatar(state, avatar_unit)
			local st = state or game_state()

			if not avatar_unit or type(st) ~= "table" or type(st.players) ~= "table" then
				return nil
			end

			for _, p in pairs(st.players) do
				local go = type(p) == "table" and p.player_go

				if go then
					local ok, av = pcall(BP._go_avatar, go)

					if ok and av == avatar_unit then
						return go
					end
				end
			end

			return nil
		end

		local function is_green_turret_unit(u)
			if not u or not Unit.alive(u) then
				return false
			end

			if EntityAux.has_component(u, "turret")
					or EntityAux.has_component(u, "launcher_turret")
					or EntityAux.has_component(u, "tesla") then
				return true
			end

			local p = unit_path_of(u)

			return p:find("hellpod_minigun_turret") ~= nil
				or p:find("hellpod_railcannon_turret") ~= nil
				or p:find("hellpod_grenade_turret") ~= nil
				or p:find("hellpod_tesla_01") ~= nil
				or p:find("mannable_turret") ~= nil
		end

		local function is_green_non_turret_path(p)
			if type(p) ~= "string" or p == "" then
				return false
			end

			return p:find("mine_01") ~= nil
				or p:find("mine_stun") ~= nil
				or p:find("minedrop") ~= nil
				or p:find("barricade") ~= nil
				or p:find("barbwire") ~= nil
				or p:find("barbed_wire") ~= nil
				or p:find("hellpod_distractor") ~= nil
				or p:find("artillery_02") ~= nil
				or p:find("uav_drone") ~= nil
		end

		local function is_red_stratagem_unit(u)
			if not u or not Unit.alive(u) then
				return false
			end

			if BP.red_units[u] then
				return true
			end

			local p = unit_path_of(u)

			if p == "" then
				return false
			end

			-- 排除手持武器、载具/机甲导弹、绿色炮台/地雷/烟雾炮击
			if p:find("wep_") or p:find("artillery_02") or p:find("smoke")
					or p:find("turret") or p:find("mine") or p:find("mechsuit")
					or p:find("homing_missile_mech") or p:find("homing_missile_anti_tank")
					or p:find("tesla") or p:find("barricade") or p:find("barbwire") or p:find("distractor") or p:find("uav_drone") then
				return false
			end

			return p:find("airstrike") ~= nil
				or p:find("dive_bomb") ~= nil
				or p:find("strafingrun") ~= nil
				or p:find("napalmstrike") ~= nil
				or p:find("napalm_area") ~= nil
				or p:find("napalm_fire") ~= nil
				or p:find("close_air_support") ~= nil
				or p:find("missile_barrage") ~= nil
				or p:find("artillery_01") ~= nil
				or p:find("artillery_shell") ~= nil
				or p:find("artillery_round") ~= nil
				or p:find("precision_artillery") ~= nil
				or p:find("orbital_strike") ~= nil
				or p:find("missile_strike") ~= nil
				or p:find("shredder") ~= nil
				or p:find("railcannon_strike") ~= nil
				or p:find("static_field") ~= nil
				or p:match("gameobjects/gameobject_airsupport_missile$") ~= nil
				or p:match("gameobjects/gameobject_artillery$") ~= nil
				or p:match("gameobjects/gameobject_missile$") ~= nil
				or p:match("gameobjects/gameobject_missile_toxic$") ~= nil
				or p:match("gameobjects/gameobject_missilestrike$") ~= nil
		end

		local function is_player_weapon_damage(atk, data, resolved_green)
			if resolved_green or not atk or not Unit.alive(atk) then
				return false
			end

			if BP.turret_proj_owner_turret[atk] or BP.turret_child_to_parent[atk] or is_red_stratagem_unit(atk) then
				return false
			end

			if BP.weapon_proj_units[atk] then
				return true
			end

			if EntityAux.has_component(atk, "equipment")
					and (EntityAux.has_component(atk, "firearm")
						or EntityAux.has_component(atk, "beamweapon")
						or EntityAux.has_component(atk, "flameweapon")
						or EntityAux.has_component(atk, "arcweapon")
						or EntityAux.has_component(atk, "launcher")
						or EntityAux.has_component(atk, "melee")) then
				return true
			end

			local p = unit_path_of(atk)

			if p == "" then
				return false
			end

			return p:find("equipment/wep_") ~= nil
				or p:find("equipment_impact_grenade_") ~= nil
				or p:find("gameobject_homing_missile_01") ~= nil
				or p:find("gameobject_homing_missile_02") ~= nil
		end

		local function register_green_unit(u, owner, force_turret, is_strat_mine)
			if not u or not Unit.alive(u) then
				return
			end

			local existing = BP.green_units[u]
			local is_t = (force_turret == true) or is_green_turret_unit(u)
			local own_go = (owner and Unit.alive(owner)) and find_player_go_for_avatar(nil, owner) or nil

			if existing then
				if owner and Unit.alive(owner) then
					existing.owner = owner
				end

				if own_go then
					existing.owner_go = own_go
				end

				if is_t then
					existing.is_turret = true
				end

				if is_strat_mine then
					existing.is_strat_mine = true
				end
			else
				BP.green_units[u] = {
					owner = owner,
					owner_go = own_go,
					is_turret = is_t,
					is_strat_mine = (is_strat_mine == true),
					in_range = true,
				}
			end
		end

		local function is_green_unit_active(u, ginfo)
			if not u or not Unit.alive(u) then
				return false
			end

			if EntityAux.has_component(u, "health") then
				local hst = safe_state(u, "health")

				if type(hst) == "table" and hst.is_dead then
					return false
				end
			end

			if EntityAux.has_component(u, "turret") then
				local tst = safe_state(u, "turret")

				if type(tst) == "table" and (tst.was_dead or tst.out_of_ammo or tst.time_to_die) then
					return false
				end
			end

			if EntityAux.has_component(u, "launcher_turret") then
				local tst = safe_state(u, "launcher_turret")

				if type(tst) == "table" and (tst.was_dead or tst.out_of_ammo or tst.time_to_die) then
					return false
				end
			end

			if EntityAux.has_component(u, "tesla") then
				local tst = safe_state(u, "tesla")

				if type(tst) == "table" and (tst.was_dead or tst.time_to_die) then
					return false
				end
			end

			if EntityAux.has_component(u, "mine") then
				local mst = safe_state(u, "mine")

				if type(mst) == "table" then
					if mst.has_exploded or mst.time_to_die then
						return false
					end

					if not mst.is_stratagem and not (type(ginfo) == "table" and ginfo.is_strat_mine) then
						return false
					end
				end
			end

			if EntityAux.has_component(u, "minedrop") then
				local ttl = safe_state(u, "time_to_live")

				if type(ttl) == "table" and type(ttl.time_until_dead) == "number" and ttl.time_until_dead <= 0 then
					return false
				end

				local md = safe_state(u, "minedrop")
				local p = unit_path_of(u)
				local is_barricade = p:find("barricade") ~= nil or p:find("barbwire") ~= nil

				if is_barricade then
					-- 铁丝网（barricade_drop）生成的 gameobject_barbwire_01 仅有 static_position，
					-- 绝不可在 6s 后失效：只要 TTL 未结束且仍有存活铁丝网段（或客机存活中）即持续有效
					if type(md) == "table" and type(md.mines) == "table" and (tonumber(md.current_mine_number) or 0) > 0 then
						local any_alive = false

						for i = 1, #md.mines do
							if md.mines[i] and Unit.alive(md.mines[i]) then
								any_alive = true

								break
							end
						end

						if not any_alive then
							return false
						end
					end
				elseif type(md) == "table" and (tonumber(md.time_active) or 0) > 6.0 then
					-- 反步兵雷/眩晕雷落地后由各枚独立地雷追踪；若主端 md.mines 仍有未爆地雷会由各枚 mine 单独判定
					return false
				end
			end

			if EntityAux.has_component(u, "spawn_area_effect") then
				local sst = safe_state(u, "spawn_area_effect")

				if type(sst) == "table" and type(sst.time_until_end) == "number" and sst.time_until_end <= 0 then
					return false
				end
			end

			if EntityAux.has_component(u, "uav_drone") then
				local ust = safe_state(u, "uav_drone")

				if type(ust) == "table" and type(ust.current_state_index) == "number" and ust.current_state_index > 2 then
					return false
				end
			end

			if EntityAux.has_component(u, "artillery") then
				local ast = safe_state(u, "artillery")

				if type(ast) == "table" and type(ast.time_active) == "number" and ast.time_active <= 0 then
					return false
				end
			end

			return true
		end

		local function apply_turret_range_mult(state, tunit, mult)
			if not tunit or not Unit.alive(tunit) then
				return
			end

			local saved = BP.turret_range_saved[tunit]

			if saved and saved.last_mult == mult and saved.ready then
				return
			end

			-- 1) TurretComponent (A/MG-11 转管机枪炮台, A/RX-34 轨道炮炮台)
			if EntityAux.has_component(tunit, "turret") then
				local mctx = master_ctx(state, "turret", tunit)
				local sctx = slave_ctx(state, "turret", tunit)
				local m_ti = mctx and type(mctx.state) == "table" and mctx.state.turret_info
				local s_wi = sctx and type(sctx.state) == "table" and sctx.state.weapon_info
					or (mctx and type(mctx.state) == "table" and mctx.state.weapon_info)
				local is_railcannon = unit_path_of(tunit):find("hellpod_railcannon_turret") ~= nil

				if not saved then
					local base_cr = type(m_ti) == "table" and tonumber(m_ti.check_for_enemies_radius) or nil
					local base_wr = type(s_wi) == "table" and tonumber(s_wi.range) or nil

					-- 组件上下文在出生首帧可能尚未挂载到 component_name_to_contexts，未就绪则下帧重试
					if not base_cr and not base_wr then
						return
					end

					saved = {
						kind = "turret",
						is_railcannon = is_railcannon,
						base_check_r = base_cr,
						base_wep_r = base_wr,
						base_attrs = (type(s_wi) == "table" and type(s_wi.attributes) == "table") and shallow_copy(s_wi.attributes) or nil,
						inst_ti = base_cr and shallow_copy(m_ti) or nil,
						inst_wi = base_wr and shallow_copy(s_wi) or nil,
						last_mult = nil,
					}
					BP.turret_range_saved[tunit] = saved
				else
					if not saved.base_check_r and type(m_ti) == "table" and tonumber(m_ti.check_for_enemies_radius) then
						saved.base_check_r = tonumber(m_ti.check_for_enemies_radius)
						saved.inst_ti = shallow_copy(m_ti)
						saved.last_mult = nil
					end

					if not saved.base_wep_r and type(s_wi) == "table" and tonumber(s_wi.range) then
						saved.base_wep_r = tonumber(s_wi.range)
						saved.base_attrs = (type(s_wi.attributes) == "table") and shallow_copy(s_wi.attributes) or nil
						saved.inst_wi = shallow_copy(s_wi)
						saved.last_mult = nil
					end
				end

				if mctx and type(mctx.state) == "table" and saved.inst_ti and saved.base_check_r then
					saved.inst_ti.check_for_enemies_radius = saved.base_check_r * mult
					mctx.state.turret_info = saved.inst_ti
				end

				if saved.inst_wi and saved.base_wep_r then
					saved.inst_wi.range = saved.base_wep_r * mult

					-- A/RX-34 轨道炮炮台：在阵地核心 +25% 加成状态下获得反重甲（无视重甲减免）；离开范围后还原
					if saved.is_railcannon then
						local attrs = saved.base_attrs and shallow_copy(saved.base_attrs) or {}

						if mult > 1.0 then
							attrs.ignore_armor = true
							attrs.armorignore = true
						end

						saved.inst_wi.attributes = attrs
					end

					if mctx and type(mctx.state) == "table" then
						mctx.state.weapon_info = saved.inst_wi
					end

					if sctx and type(sctx.state) == "table" then
						sctx.state.weapon_info = saved.inst_wi

						-- 同步重建射线闭包以使实际弹道最大射程与反重甲属性跟随变化
						local em = state and state.entity_manager
						local comp = em and em.components and em.components.turret

						if comp and comp.world_proxy and type(WeaponUtility) == "table" and type(WeaponUtility.shoot_ray_callback) == "function" then
							pcall(function()
								local world = comp.world_proxy:get_world()
								local pw = World.physics_world(world)
								local upg = LoadoutSettings.get_upgraded_settings(tunit)
								local expl = type(upg) == "table" and upg.explosive_info or nil
								local cb = WeaponUtility.shoot_ray_callback(tunit, sctx, comp, { x = 0, y = 0, z = 0 }, false, saved.inst_wi, expl, sctx.state.owner_unit)

								sctx.state.raycast_slave = PhysicsWorld.make_raycast(pw, cb, "all", "collision_filter", "damage_ray")
							end)
						end
					end
				end

				local need_m = (mctx ~= nil) or (EntityAux.owned and EntityAux.owned(tunit) == true)

				saved.last_mult = mult
				saved.ready = (not need_m or saved.base_check_r ~= nil) and (saved.base_wep_r ~= nil)

				return
			end

			-- 2) LauncherTurretComponent (A/GL-8 发射器炮台)
			if EntityAux.has_component(tunit, "launcher_turret") then
				local mctx = master_ctx(state, "launcher_turret", tunit)
				local m_ti = mctx and type(mctx.state) == "table" and mctx.state.turret_info

				if not saved then
					local base_cr = type(m_ti) == "table" and tonumber(m_ti.check_for_enemies_radius) or nil

					if not base_cr then
						return
					end

					saved = {
						kind = "launcher_turret",
						base_check_r = base_cr,
						inst_ti = shallow_copy(m_ti),
						last_mult = nil,
					}
					BP.turret_range_saved[tunit] = saved
				end

				if mctx and type(mctx.state) == "table" and saved.inst_ti and saved.base_check_r then
					saved.inst_ti.check_for_enemies_radius = saved.base_check_r * mult
					mctx.state.turret_info = saved.inst_ti
				end

				saved.last_mult = mult
				saved.ready = true

				return
			end

			-- 3) TeslaComponent (A/AC-6 特斯拉塔)
			if EntityAux.has_component(tunit, "tesla") then
				local mctx = master_ctx(state, "tesla", tunit)
				local sctx = slave_ctx(state, "tesla", tunit)
				local m_ti = mctx and type(mctx.state) == "table" and mctx.state.tesla_info
				local s_ti = sctx and type(sctx.state) == "table" and sctx.state.tesla_info

				if not saved then
					local base_r = (mctx and type(mctx.state) == "table" and tonumber(mctx.state._hb_base_range))
						or (type(m_ti) == "table" and tonumber(m_ti.range))
						or (type(s_ti) == "table" and tonumber(s_ti.range))
						or nil

					if type(base_r) ~= "number" then
						return
					end

					saved = {
						kind = "tesla",
						base_tesla_r = base_r,
						inst_ti = (mctx and type(mctx.state) == "table" and mctx.state._hb_inst_ti)
							or (type(m_ti) == "table" and shallow_copy(m_ti))
							or nil,
						inst_s_ti = type(s_ti) == "table" and shallow_copy(s_ti) or nil,
						last_mult = nil,
					}
					BP.turret_range_saved[tunit] = saved
				else
					if not saved.inst_ti and type(m_ti) == "table" then
						saved.inst_ti = (mctx and type(mctx.state) == "table" and mctx.state._hb_inst_ti) or shallow_copy(m_ti)
						saved.last_mult = nil
					end

					if not saved.inst_s_ti and type(s_ti) == "table" then
						saved.inst_s_ti = shallow_copy(s_ti)
						saved.last_mult = nil
					end
				end

				if type(saved.base_tesla_r) == "number" then
					local nr = saved.base_tesla_r * mult

					if mctx and type(mctx.state) == "table" and saved.inst_ti then
						saved.inst_ti.range = nr
						mctx.state.tesla_info = saved.inst_ti
					end

					if sctx and type(sctx.state) == "table" and saved.inst_s_ti then
						saved.inst_s_ti.range = nr
						sctx.state.tesla_info = saved.inst_s_ti
					end
				end

				local need_m = (mctx ~= nil) or (EntityAux.owned and EntityAux.owned(tunit) == true)

				saved.last_mult = mult
				saved.ready = (not need_m or saved.inst_ti ~= nil) and (saved.inst_s_ti ~= nil)

				return
			end

			-- 4) AT-47 反坦克炮台（mannable_turret_01，自身或挂点 weapon 具有 firearm）
			local weapons = {}

			if EntityAux.has_component(tunit, "firearm") then
				weapons[#weapons + 1] = tunit
			end

			if EntityAux.has_component(tunit, "seat") then
				local sst = EntityAux.state(tunit, "seat")

				if type(sst) == "table" and type(sst.seat_weapon_units) == "table" then
					for _, wu in pairs(sst.seat_weapon_units) do
						if type(wu) == "table" then
							for _, sub in pairs(wu) do
								if sub and Unit.alive(sub) then
									BP.turret_child_to_parent[sub] = tunit
									weapons[#weapons + 1] = sub
								end
							end
						elseif wu and Unit.alive(wu) then
							BP.turret_child_to_parent[wu] = tunit
							weapons[#weapons + 1] = wu
						end
					end
				end
			end

			if #weapons > 0 then
				if not saved then
					saved = { kind = "mannable", last_mult = nil }
					BP.turret_range_saved[tunit] = saved
				end

				for _, wu in ipairs(weapons) do
					if EntityAux.has_component(wu, "firearm") then
						if mult == 1.0 then
							pcall(EntityAux.queue_command_slave, wu, "firearm", "reset_range_multiplier")
						else
							pcall(EntityAux.queue_command_slave, wu, "firearm", "set_range_multiplier", mult)
						end
					end
				end

				saved.last_mult = mult
				saved.ready = true
			end
		end

		function BP.get_scavenger_samples(owner_unit, state)
			local st = state or game_state()
			local best = tonumber(BP.match_samples) or 0

			if type(st) == "table" and type(st.players) == "table" then
				for _, p in pairs(st.players) do
					local go = type(p) == "table" and p.player_go

					if go then
						local ok_s, smp = pcall(BP._go_samples, go)

						if ok_s and type(smp) == "number" then
							local ok_av, av = pcall(BP._go_avatar, go)

							if ok_av and av == owner_unit then
								return math.max(0, math.floor(math.max(smp, best)))
							end

							if smp > best then
								best = smp
							end
						end
					end
				end
			end

			return math.max(0, math.floor(best))
		end

		BP.picked_sample_units = BP.picked_sample_units or setmetatable({}, { __mode = "k" })

		function BP.is_no_sample_map(state)
			local st = state or game_state()

			if type(st) ~= "table" then
				return false
			end

			if (tonumber(BP.match_samples) or 0) > 0 then
				return false
			end

			if type(st.players) == "table" then
				for _, p in pairs(st.players) do
					local go = type(p) == "table" and p.player_go

					if go then
						local ok_s, smp = pcall(BP._go_samples, go)

						if ok_s and type(smp) == "number" and smp > 0 then
							return false
						end
					end
				end
			end

			local gl = st.generated_level
			local mtype = type(gl) == "table" and gl.mission_type_name or nil

			if not mtype then
				local ds = rawget(_G, "DifficultySettings")
				local seed = st.mission_seed or (type(gl) == "table" and gl.seed) or nil

				if type(ds) == "table" and type(ds.get_mission_type) == "function" and seed ~= nil then
					local ok_m, mt = pcall(ds.get_mission_type, seed)

					if ok_m and type(mt) == "string" then
						mtype = mt
					end
				end
			end

			if type(mtype) == "string" and mtype ~= "" and mtype ~= "mission" then
				return true
			end

			if type(st.get_num_spawned_research_samples) == "function" then
				local ok_n, n = pcall(st.get_num_spawned_research_samples, st)

				if ok_n and type(n) == "number" then
					if n > 0 then
						return false
					end

					return true
				end
			end

			if type(st.num_research_samples) == "number" and st.num_research_samples <= 0 then
				return true
			end

			if st._hb_no_samples == true then
				return true
			end

			return false
		end

		function BP.get_scavenger_mult(owner_unit, state)
			if BP.is_no_sample_map(state) then
				return 1.10
			end

			return 0.85 + 0.03 * BP.get_scavenger_samples(owner_unit, state)
		end

		function BP.get_scavenger_hp_mult(owner_unit, state)
			return BP.get_scavenger_mult(owner_unit, state)
		end

		function BP.get_scavenger_regen_mult(owner_unit, state)
			return BP.get_scavenger_mult(owner_unit, state)
		end

		function BP.get_scavenger_reload_mult(owner_unit, state)
			return BP.get_scavenger_mult(owner_unit, state)
		end

		function BP.apply_scavenger_regen(unit, state)
			if not active() or not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "health") then
				return false
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "health"))
				or (EntityAux.owned and EntityAux.owned(unit))

			if not has_master then
				return false
			end

			local hst = EntityAux.state_master(unit, "health")

			if type(hst) ~= "table" then
				return false
			end

			local cur = tonumber(hst.hitpoints_decay)

			-- 若外部引擎改写了 hitpoints_decay（如倒地掉血变为正数，或起身恢复默认 -2），同步重采样基值
			if cur ~= nil and hst._hb_bp_scav_decay_applied ~= nil
					and math.abs(cur - hst._hb_bp_scav_decay_applied) > 1e-4 then
				if cur < 0 then
					hst._hb_bp_scav_decay_orig = cur
				else
					hst._hb_bp_scav_decay_orig = nil
					hst._hb_bp_scav_decay_applied = nil

					return false
				end
			end

			if hst._hb_bp_scav_decay_orig == nil then
				if cur ~= nil and cur < 0 then
					hst._hb_bp_scav_decay_orig = cur
				else
					return false
				end
			end

			if hst._hb_bp_scav_decay_orig >= 0 then
				return false
			end

			local want = hst._hb_bp_scav_decay_orig * BP.get_scavenger_regen_mult(unit, state)

			if cur == nil or math.abs(cur - want) > 1e-4 then
				hst.hitpoints_decay = want
				hst.dirty = true
			end

			hst._hb_bp_scav_decay_applied = want
			BP.scav_regen_units[unit] = true

			return true
		end

		function BP.restore_scavenger_regen(unit, state)
			if not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "health") then
				BP.scav_regen_units[unit] = nil

				return false
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "health"))
				or (EntityAux.owned and EntityAux.owned(unit))

			if has_master then
				local hst = EntityAux.state_master(unit, "health")

				if type(hst) == "table" and hst._hb_bp_scav_decay_orig ~= nil then
					local cur = tonumber(hst.hitpoints_decay)

					if cur == nil or hst._hb_bp_scav_decay_applied == nil
							or math.abs(cur - hst._hb_bp_scav_decay_applied) <= 1e-4 then
						hst.hitpoints_decay = hst._hb_bp_scav_decay_orig
						hst.dirty = true
					end

					hst._hb_bp_scav_decay_orig = nil
					hst._hb_bp_scav_decay_applied = nil
				end
			end

			BP.scav_regen_units[unit] = nil

			return true
		end

		-- 装填大师被动：个人武器（主/副/支援）脱手满 5 秒后自动消耗备弹换满弹（类似 Apex 金弹匣）
		-- 多发武器仅在当前弹匣 < 50% 时触发；单发武器弹空（0 < 0.5）触发；激光武器仅在过热时换散热片；
		-- 期间切回手里立即重置计时；仅作用于潜兵个人武器，绝不影响载具/机甲武器。
		function BP.update_rm_holster_autoreload(state, dt)
			local timers = BP.rm_holster_timers
			local seen = BP._rm_holster_seen

			for k in pairs(seen) do
				seen[k] = nil
			end

			if type(state) ~= "table" or type(state.players) ~= "table" then
				for wu in pairs(timers) do
					timers[wu] = nil
				end

				return
			end

			local threshold = tonumber(BP.RM_HOLSTER_RELOAD_SEC) or 5.0

			for _, p in pairs(state.players) do
				local unit = BP._owned_avatar(type(p) == "table" and p.player_go or nil)

				if unit and Unit.alive(unit) and get_perk(unit, state) == "perk_reload_master"
						and EntityAux.has_component(unit, "inventory") then
					local hst = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health")

					if not (type(hst) == "table" and hst.is_dead) then
						local inv = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory") and EntityAux.state_master(unit, "inventory"))
							or EntityAux.state_master(unit, "inventory")
						local cst = EntityAux.has_component(unit, "character") and EntityAux.state_master(unit, "character")
						local cur_wep = (type(inv) == "table" and inv.current_weapon)
							or (type(cst) == "table" and cst.current_weapon)
							or nil

						if type(inv) == "table" and cur_wep ~= nil then
							for i = 1, 3 do
								local slot = WEAPON_PERK_SLOTS[i]
								local wu = inv[slot]

								if wu and wu ~= cur_wep and Unit.alive(wu) and EntityAux.owned(wu) then
									local cname, ctx = get_weapon_comp(state, wu)
									local st = ctx and ctx.state

									if cname and cname ~= "arcweapon" and type(st) == "table" then
										local is_reloading = (st.is_reloading == true) or ((tonumber(st.reload_time) or -1) > 0)

										if not is_reloading then
											local wi = st.weapon_info or (ctx.settings and ctx.settings.weapon_info)
											local attrs = (type(st.attributes) == "table" and st.attributes)
												or (type(wi) == "table" and type(wi.attributes) == "table" and wi.attributes)
												or nil

											if cname == "beamweapon" then
												local need_ice = (st.overheated == true) or (st.reloadable == true) or ((tonumber(st.heat) or 0) >= 1.0)
												local cur_mags = tonumber(st.num_mags) or 0
												local inf = (st.infinite_mags == true)

												if need_ice and (inf or cur_mags >= 1) then
													local elapsed = (timers[wu] or 0) + dt

													if elapsed >= threshold then
														local next_mags = inf and cur_mags or math.max(0, cur_mags - 1)

														pcall(EntityAux.queue_command_master, wu, "beamweapon", "set_ammo", {
															num_mags = next_mags,
															num_rounds = 0,
														})
														st.overheated = false
														st.reloadable = false
														st.dirty = true

														if EntityAux.queue_command_slave then
															pcall(EntityAux.queue_command_slave, wu, "beamweapon", "reload_done")
														end

														timers[wu] = nil
													else
														timers[wu] = elapsed
														seen[wu] = true
													end
												end
											elseif st.reloadable ~= false then
												local cap = tonumber(st.magazine_capacity)
													or (type(wi) == "table" and tonumber(wi.magazine_capacity))
													or 0
												local rounds = tonumber(st.rounds)

												if cap > 0 and rounds ~= nil and rounds < cap * 0.5 then
													local assisted = (st.assisted_reload == true)
														or (type(attrs) == "table" and attrs.assisted_reload == true)
													local single_round = (type(attrs) == "table" and attrs.add_single_rounds == true)
													local inf = (st.infinite_mags == true)
													local cur_mags = tonumber(st.num_mags) or 0
													local can_reload = false
													local bp_unit = nil

													if assisted then
														local inv_bp = inv.backpack or inv.backpack_unit
														local cand = st.backpack_for_reload

														if not (cand and Unit.alive(cand) and cand == inv_bp) then
															cand = inv_bp
														end

														if cand and Unit.alive(cand) and EntityAux.has_component(cand, "ammo_backpack") then
															local req = type(attrs) == "table" and attrs.self_reload_required_item
															local cpath = unit_path_of(cand)
															local matches = (cand == st.backpack_for_reload)
																or (type(req) == "string" and ((Unit.is_a and Unit.is_a(cand, req)) or cpath == req))
																or (cpath:find("rpg_backpack") ~= nil)
																or (cpath:find("missile_launcher_backpack") ~= nil)

															if matches then
																local bp_st = (EntityAux.has_component_master and EntityAux.has_component_master(cand, "ammo_backpack") and EntityAux.state_master(cand, "ammo_backpack"))
																	or EntityAux.state_master(cand, "ammo_backpack")
																	or EntityAux.state(cand, "ammo_backpack")

																if type(bp_st) == "table" and (tonumber(bp_st.num_uses) or 0) >= 1 then
																	can_reload = true
																	bp_unit = cand
																end
															end
														end
													elseif inf or cur_mags >= 1 then
														can_reload = true
													end

													if can_reload then
														local elapsed = (timers[wu] or 0) + dt

														if elapsed >= threshold then
															if assisted and bp_unit then
																pcall(EntityAux.queue_command_master, bp_unit, "ammo_backpack", "backpack_used", 1)
																pcall(EntityAux.queue_command_master, wu, cname, "set_ammo", {
																	num_rounds = cap,
																	infinite_mags = st.infinite_mags,
																})
															elseif single_round then
																local need = math.max(0, cap - rounds)
																local take = inf and need or math.min(need, cur_mags)
																local next_mags = inf and cur_mags or math.max(0, cur_mags - take)

																pcall(EntityAux.queue_command_master, wu, cname, "set_ammo", {
																	num_mags = next_mags,
																	num_rounds = math.min(cap, rounds + take),
																	infinite_mags = st.infinite_mags,
																})
															else
																local next_mags = inf and cur_mags or math.max(0, cur_mags - 1)

																pcall(EntityAux.queue_command_master, wu, cname, "set_ammo", {
																	num_mags = next_mags,
																	num_rounds = cap,
																	infinite_mags = st.infinite_mags,
																})
															end

															st.dirty = true

															if EntityAux.queue_command_slave then
																pcall(EntityAux.queue_command_slave, wu, cname, "reload_done")
															end

															timers[wu] = nil
														else
															timers[wu] = elapsed
															seen[wu] = true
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

			for wu in pairs(timers) do
				if not seen[wu] then
					timers[wu] = nil
				end
			end
		end

		function BP.get_scavenger_defense_mult(owner_unit, state)
			local m = BP.get_scavenger_mult(owner_unit, state)

			return 1.0 / math.max(0.1, m)
		end

		function BP.get_scavenger_cd_mult(owner_unit, state)
			local m = BP.get_scavenger_mult(owner_unit, state)

			return 1.0 / math.max(0.1, m)
		end

		function BP.get_scavenger_speed_mult(owner_unit, state)
			if BP.is_no_sample_map(state) then
				return 1.05
			end

			return 0.85 + 0.015 * BP.get_scavenger_samples(owner_unit, state)
		end

		function BP.apply_scavenger_cd(unit, state)
			if not active() or not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
				return false
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory"))
				or (EntityAux.owned and EntityAux.owned(unit))

			if not has_master then
				return false
			end

			local inv = EntityAux.state_master(unit, "inventory")

			if type(inv) ~= "table" then
				return false
			end

			if inv._hb_bp_scav_cd_orig == nil then
				inv._hb_bp_scav_cd_orig = tonumber(inv.stratagem_cooldown_multiplier) or 1.0
			end

			local want = inv._hb_bp_scav_cd_orig * BP.get_scavenger_cd_mult(unit, state)

			if math.abs((tonumber(inv.stratagem_cooldown_multiplier) or 1.0) - want) > 1e-4 then
				inv.stratagem_cooldown_multiplier = want
			end

			BP.scav_cd_units[unit] = true

			return true
		end

		function BP.restore_scavenger_cd(unit, state)
			if not unit or not Unit.alive(unit) or not EntityAux.has_component(unit, "inventory") then
				BP.scav_cd_units[unit] = nil

				return false
			end

			local has_master = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory"))
				or (EntityAux.owned and EntityAux.owned(unit))

			if has_master then
				local inv = EntityAux.state_master(unit, "inventory")

				if type(inv) == "table" and inv._hb_bp_scav_cd_orig ~= nil then
					inv.stratagem_cooldown_multiplier = inv._hb_bp_scav_cd_orig
					inv._hb_bp_scav_cd_orig = nil
				end
			end

			BP.scav_cd_units[unit] = nil

			return true
		end

		function BP.grant_scavenger_sample_resupply(state)
			local st = state or game_state()

			if type(st) ~= "table" or type(st.players) ~= "table" then
				return
			end

			local bg = rawget(_G, "BetterGear")
			local gcap = (type(bg) == "table" and type(bg._desired_grenade_cap) == "function" and bg._desired_grenade_cap(true))
				or tonumber(rawget(_G, "_hb_grenade_cap"))
				or 3

			for _, p in pairs(st.players) do
				local unit = BP._owned_avatar(type(p) == "table" and p.player_go or nil)

				if unit and Unit.alive(unit) and get_perk(unit, st) == "perk_scavenger"
						and EntityAux.has_component(unit, "inventory") then
					local inv = (EntityAux.has_component_master and EntityAux.has_component_master(unit, "inventory") and EntityAux.state_master(unit, "inventory"))
						or EntityAux.state_master(unit, "inventory")
						or EntityAux.state(unit, "inventory")

					if type(inv) == "table" then
						for _, wslot in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
							local wu = inv[wslot]

							if wu and Unit.alive(wu) then
								if EntityAux.has_interface and EntityAux.has_interface(wu, "weapon")
										and EntityAux.queue_command_master_interface then
									pcall(EntityAux.queue_command_master_interface, wu, "weapon", "ammo_pickup", unit)
								else
									local cname = select(1, get_weapon_comp(st, wu))

									if cname and EntityAux.queue_command_master then
										pcall(EntityAux.queue_command_master, wu, cname, "ammo_pickup", unit)
									end
								end
							end
						end

						local bpu = inv.backpack

						if bpu and Unit.alive(bpu) then
							local bpath = unit_path_of(bpu)

							if bpath:find("wep_rpg_backpack") or bpath:find("wep_missile_launcher_backpack") then
								if EntityAux.has_interface and EntityAux.has_interface(bpu, "backpack")
										and EntityAux.queue_command_master_interface then
									pcall(EntityAux.queue_command_master_interface, bpu, "backpack", "ammo_pickup", unit)
								elseif EntityAux.queue_command_master then
									pcall(EntityAux.queue_command_master, bpu, "ammo_backpack", "ammo_pickup", unit)
								end
							end
						end

						local cur_g = tonumber(inv.num_grenades) or tonumber(inv.grenades) or 0
						local next_g = math.min(gcap, cur_g + 1)

						if next_g > cur_g then
							if EntityAux.queue_command_master then
								pcall(EntityAux.queue_command_master, unit, "inventory", "set_grenades", next_g)
							else
								inv.num_grenades = next_g
							end
						end

						-- 拾取样本后立即同步最新战备冷却、回血速度、最大血量与换弹速度（无需等下一次周期）
						pcall(BP.apply_scavenger_cd, unit, st)
						pcall(BP.apply_scavenger_regen, unit, st)

						local bus = rawget(_G, "HellBoxBus")

						if type(bus) == "table" then
							bus._hp_scan_acc = 1.0

							if type(bus.apply_unit_hp) == "function" and type(bus.hp_mult) == "function" then
								pcall(bus.apply_unit_hp, st, unit, bus.hp_mult(st, unit))
							end
						end

						for _, wslot in ipairs({ "primary_weapon", "sidearm_weapon", "support_weapon" }) do
							local wu = inv[wslot]

							if wu and Unit.alive(wu) then
								pcall(apply_weapon_perk_mods, st, wu, "perk_scavenger", false, wslot == "support_weapon", unit)
							end
						end
					end
				end
			end
		end

		local function resolve_lasersight_crit_mult(owner, atk, target_unit, data, resolved_green, gs)
			if BP._in_explosion or not atk or not Unit.alive(atk) then
				return 1.0
			end

			if data.damage_type == "melee" or type(data.surface_effect_info) ~= "table" then
				return 1.0
			end

			if not is_player_weapon_damage(atk, data, resolved_green) or is_trident_unit(atk) then
				return 1.0
			end

			local is_df = EntityAux.has_component(atk, "firearm") or EntityAux.has_component(atk, "beamweapon")

			if not is_df then
				local cname = select(1, get_weapon_comp(gs, atk))
				is_df = is_direct_fire_comp(cname)
			end

			if not is_df then
				return 1.0
			end

			local crit_ang = (type(WeaponUtility) == "table" and tonumber(WeaponUtility.CRITICAL_ANGLE)) or (math.pi * 0.125)
			local ang = tonumber(data.angle_incidence)

			if not ang or ang >= crit_ang then
				return 1.0
			end

			if target_unit and Unit.alive(target_unit) and EntityAux.has_component(target_unit, "shield") then
				local sh = EntityAux.state(target_unit, "shield")

				if type(sh) == "table" and (tonumber(sh.shieldpoints) or 0) > 0 then
					return 1.0
				end
			end

			local is_sup = nil

			if EntityAux.has_component(owner, "inventory") then
				local inv = (EntityAux.has_component_master and EntityAux.has_component_master(owner, "inventory") and EntityAux.state_master(owner, "inventory"))
					or EntityAux.state(owner, "inventory")

				if type(inv) == "table" then
					if inv.support_weapon == atk then
						is_sup = true
					elseif inv.primary_weapon == atk or inv.sidearm_weapon == atk then
						is_sup = false
					end
				end
			end

			if is_sup == nil then
				if BP.support_weapon_units[atk] ~= nil then
					is_sup = BP.support_weapon_units[atk] == true
				else
					local lsm = rawget(_G, "LuaSettingsManager")
					local ok_s, s = false, nil
					if type(lsm) == "table" and type(lsm.get_settings_by_unit) == "function" then
						ok_s, s = pcall(lsm.get_settings_by_unit, lsm, atk)
					end
					is_sup = (ok_s and type(s) == "table" and s.pickup_info ~= nil) or false
				end
			end

			return is_sup and 1.30 or 1.10
		end

		-- 防御端倍率（<1 为减伤，>1 为增伤）
		function BP.get_incoming_defense_mult(unit)
			if not unit or not Unit.alive(unit) then
				return 1.0
			end

			local gs = game_state()

			if EntityAux.has_component(unit, "character") then
				local pk = get_perk(unit, gs)

				if pk == "perk_heavy_armor" then
					return 0.80
				elseif pk == "perk_fortress_core" then
					local fp = BP.fortress_player[unit]

					return (type(fp) == "table" and fp.in_zone) and 0.95 or 1.10
				elseif pk == "perk_scavenger" then
					return BP.get_scavenger_defense_mult(unit, gs)
				end

				return 1.0
			end

			if EntityAux.has_component(unit, "vehicle") then
				local sst = EntityAux.has_component(unit, "seat") and EntityAux.state(unit, "seat")
				local driver = type(sst) == "table" and type(sst.seated_units) == "table" and sst.seated_units[1] or nil

				if driver and Unit.alive(driver) and get_perk(driver, gs) == "perk_driver_license" then
					return 0.80
				end
			end

			local ginfo = BP.green_units[unit]

			if type(ginfo) == "table" and ginfo.is_turret and ginfo.owner and Unit.alive(ginfo.owner) then
				if get_perk(ginfo.owner, gs) == "perk_fortress_core" then
					return ginfo.in_range and 0.75 or 1.0
				end
			end

			return 1.0
		end

		-- 攻击端统一倍率结算
		function BP.compute_outgoing_damage_mult(target_unit, data)
			if type(data) ~= "table" then
				return 1.0
			end

			local gs = game_state()
			local atk = data.attacker_unit or data.weapon_unit
			local owner = data.owner_unit

			-- 若为 A/GL-8 炮台抛射物或 AT-47 挂点武器，映射回对应防御塔本体
			local resolved_green = nil

			if atk and Unit.alive(atk) then
				local parent_t = BP.turret_proj_owner_turret[atk] or BP.turret_child_to_parent[atk]

				if parent_t and BP.green_units[parent_t] then
					resolved_green = BP.green_units[parent_t]
				elseif BP.green_units[atk] then
					resolved_green = BP.green_units[atk]
				end
			end

			-- 兜底反查 owner_unit
			if (not owner or not Unit.alive(owner)) and resolved_green and resolved_green.owner and Unit.alive(resolved_green.owner) then
				owner = resolved_green.owner
			elseif (not owner or not Unit.alive(owner)) and atk and BP.red_units[atk] and type(BP.red_units[atk]) ~= "boolean" and Unit.alive(BP.red_units[atk]) then
				owner = BP.red_units[atk]
			end

			if not owner or not Unit.alive(owner) then
				return 1.0
			end

			local mult = 1.0
			local pk = get_perk(owner, gs)

			-- 0) 激光瞄准模块：直射武器（非三叉戟）暴击命中时，护甲减免结算后主/副武器 +10%（×1.10）、支援战备武器 +30%（×1.30）
			if pk == "perk_lasersight" and owner ~= target_unit then
				local lm = resolve_lasersight_crit_mult(owner, atk, target_unit, data, resolved_green, gs)

				if lm ~= 1.0 then
					mult = mult * lm
				end
			end

			-- 1) 静默协议：破隐前 1.5s 武器伤害 +100%（×2，仅潜兵手持武器生效）
			if owner ~= target_unit and BP.is_mysterious_ambush(owner) and is_player_weapon_damage(atk, data, resolved_green) then
				mult = mult * 2.0
			end

			-- 2) 阵地核心：
			--    - 己方防御塔：30m 内 +25%（×1.25），30m 外保持原本 100%（×1.0）
			--    - 己方非防御塔绿战备（如地雷/反步兵屏障）：30m 内 +25%（×1.25），30m 外不变
			--    - 自身攻击（非绿战备来源）：在自己绿色战备或阵地目标 30m 内 +5%（×1.05），不在范围 -10%（×0.90）
			if pk == "perk_fortress_core" then
				if resolved_green and resolved_green.owner == owner then
					if resolved_green.in_range then
						mult = mult * 1.25
					end
				elseif owner ~= target_unit then
					local fp = BP.fortress_player[owner]

					mult = mult * ((type(fp) == "table" and fp.in_zone) and 1.05 or 0.90)
				end
			end

			-- 3) 拾荒者：常规地图初始 85% + 每样本 3.5%；无样本图固定 115%（仅对选该天赋者生效）
			if pk == "perk_scavenger" and owner ~= target_unit then
				mult = mult * BP.get_scavenger_mult(owner, gs)
			end

			-- 4) 轨道火力权限：所有红色进攻战备伤害 +25%（×1.25）
			if pk == "perk_orbital_authority" and owner ~= target_unit and atk and is_red_stratagem_unit(atk) then
				mult = mult * 1.25
			end

			return mult
		end

		function BP.hook_new_perks()
			-- 0) 拾荒者血量总线贡献（走 HellBoxBus "hp"；无人带拾荒者时 active_fn 返回 false 零开销早退）
			if not BP._scav_hp_bus_done then
				local bus = rawget(_G, "HellBoxBus")

				if type(bus) == "table" and type(bus.add) == "function" then
					bus.add("hp", "hb_bp_scavenger", function(state, unit)
						if not unit or not BP.scav_active_units[unit] then
							return 1.0
						end

						return BP.get_scavenger_hp_mult(unit, state)
					end, function()
						return active() and next(BP.scav_active_units) ~= nil
					end)
					BP._scav_hp_bus_done = true
				end
			end

			-- A) 样本拾取计数 + 拾荒者自动回 1 格弹药与 1 颗手雷 Hook
			local sg = rawget(_G, "StateGame")

			if type(sg) == "table" and type(sg.on_research_sample_picked_up) == "function" and not rawget(sg, "_hb_bp_samples") then
				local orig_smp = sg.on_research_sample_picked_up

				sg.on_research_sample_picked_up = function(self, sample_unit, ...)
					local dup = sample_unit ~= nil and BP.picked_sample_units[sample_unit] == true

					if sample_unit ~= nil then
						BP.picked_sample_units[sample_unit] = true
					end

					local res = { orig_smp(self, sample_unit, ...) }

					if not dup then
						BP.match_samples = (tonumber(BP.match_samples) or 0) + 1

						if active() then
							pcall(BP.grant_scavenger_sample_resupply, self)
						end
					end

					return unpack(res)
				end
				sg._hb_bp_samples = true
			end

			-- B) Hellpod 落地记录绿色/红色战备单位与归属（涵盖全部炮台、AT-47、特斯拉塔、干扰信标等）
			local hp = rawget(_G, "HellpodComponent")

			if type(hp) == "table" and type(hp.setup_master) == "function" and not rawget(hp, "_hb_bp_track") then
				local orig_hp = hp.setup_master

				hp.setup_master = function(self, unit, ctx, data, ...)
					local res = { orig_hp(self, unit, ctx, data, ...) }

					pcall(function()
						local st = type(ctx) == "table" and ctx.state
						local si = type(st) == "table" and st.stratagem_info
						local su = type(st) == "table" and st.stratagem_unit
						local own = type(st) == "table" and st.owner_unit

						if su and Unit.alive(su) and type(si) == "table" then
							if si.stratagem_type == "defensive" then
								register_green_unit(su, own, is_green_turret_unit(su))
							elseif si.stratagem_type == "offensive" then
								BP.red_units[su] = own or true
							end
						end
					end)

					return unpack(res)
				end
				hp._hb_bp_track = true
			end

			-- C) 绿色战备各组件 setup_master 追踪归属 + 特斯拉塔动态射程代理
			for _, pair in ipairs({
				{ "TurretComponent", true },
				{ "LauncherTurretComponent", true },
				{ "MineComponent", false },
				{ "MinedropComponent", false },
				{ "DistractorComponent", false },
				{ "UavDroneComponent", false },
			}) do
				local cname, is_t = pair[1], pair[2]
				local comp = rawget(_G, cname)

				if type(comp) == "table" and type(comp.setup_master) == "function" and not rawget(comp, "_hb_bp_green") then
					local orig_sm = comp.setup_master

					comp.setup_master = function(self, unit, ctx, data, ...)
						local res = { orig_sm(self, unit, ctx, data, ...) }

						pcall(function()
							local own = (type(data) == "table" and data.owner_unit)
								or (type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.owner_unit)

							if cname == "MineComponent" then
								local mst = type(ctx) == "table" and ctx.state

								if type(mst) == "table" and mst.is_stratagem then
									register_green_unit(unit, own, false, true)
								end
							else
								register_green_unit(unit, own, is_t, false)
							end
						end)

						return unpack(res)
					end
					comp._hb_bp_green = true
				end
			end

			local tc = rawget(_G, "TeslaComponent")

			if type(tc) == "table" and type(tc.setup_master) == "function" and not rawget(tc, "_hb_bp_tesla") then
				local orig_tsm = tc.setup_master

				tc.setup_master = function(self, unit, ctx, data, ...)
					local res = { orig_tsm(self, unit, ctx, data, ...) }

					pcall(function()
						local st = type(ctx) == "table" and ctx.state
						local own = (type(data) == "table" and data.owner_unit) or (type(st) == "table" and st.owner_unit)

						register_green_unit(unit, own, true)

						-- 包装 overlap_callback，使特斯拉塔 per-instance tesla_info.range 动态生效且不污染共享模板
						if type(st) == "table" and type(st.tesla_info) == "table" and type(st.overlap_callback) == "function" then
							local orig_ti = st.tesla_info
							local inst_ti = shallow_copy(orig_ti)

							st._hb_base_range = tonumber(orig_ti.range) or 8
							st._hb_inst_ti = inst_ti
							st.tesla_info = inst_ti

							local orig_cb = st.overlap_callback

							st.overlap_callback = function(actors)
								local saved_r = orig_ti.range

								orig_ti.range = inst_ti.range

								local ok, err = pcall(orig_cb, actors)

								orig_ti.range = saved_r

								if not ok then
									log("tesla_cb err: " .. tostring(err))
								end
							end
						end
					end)

					return unpack(res)
				end
				tc._hb_bp_tesla = true
			end

			-- D) A/GL-8 发射器炮台抛射物归属追踪（关联抛射物 -> 发射它的炮台，便于计算 ±25% 炮台伤害）
			local ltc = rawget(_G, "LauncherTurretComponent")

			if type(ltc) == "table" and type(ltc.do_fire) == "function" and not rawget(ltc, "_hb_bp_proj") then
				local orig_df = ltc.do_fire

				ltc.do_fire = function(self, unit, state_tbl, ...)
					local prev = BP._launching_turret_unit

					BP._launching_turret_unit = unit

					local ok, r1, r2, r3 = pcall(orig_df, self, unit, state_tbl, ...)

					BP._launching_turret_unit = prev

					if not ok then
						error(r1)
					end

					return r1, r2, r3
				end
				ltc._hb_bp_proj = true
			end

			-- D2) 手持发射器武器抛射物归属追踪（雷鸣/榴弹/突击队等，供静默协议 1.5s 武器增伤识别）
			local lc = rawget(_G, "LauncherComponent")

			if type(lc) == "table" and type(lc.do_fire) == "function" and not rawget(lc, "_hb_bp_wproj") then
				local orig_ldf = lc.do_fire

				lc.do_fire = function(self, unit, state_tbl, ...)
					local prev = BP._launching_weapon_unit

					if unit and Unit.alive(unit) and EntityAux.has_component(unit, "equipment") then
						BP._launching_weapon_unit = unit
					end

					local ok, r1, r2, r3 = pcall(orig_ldf, self, unit, state_tbl, ...)

					BP._launching_weapon_unit = prev

					if not ok then
						error(r1)
					end

					return r1, r2, r3
				end
				lc._hb_bp_wproj = true
			end

			local es = rawget(_G, "EntitySpawner")

			if type(es) == "table" and type(es.spawn_entity) == "function" and not rawget(es, "_hb_bp_proj") then
				local orig_se = es.spawn_entity

				es.spawn_entity = function(self, unit_path, ...)
					local spawned = orig_se(self, unit_path, ...)

					if BP._launching_turret_unit and spawned and Unit.alive(spawned) then
						BP.turret_proj_owner_turret[spawned] = BP._launching_turret_unit
					elseif BP._launching_weapon_unit and spawned and Unit.alive(spawned) then
						BP.weapon_proj_units[spawned] = true
					end

					return spawned
				end
				es._hb_bp_proj = true
			end

			-- E) 区域效果 & 红色进攻战备追踪（反步兵屏障 / 烟雾炮击 / 燃烧区域 / 全部红战备）
			local sae = rawget(_G, "SpawnAreaEffectComponent")

			if type(sae) == "table" and type(sae.setup_master) == "function" and not rawget(sae, "_hb_bp_area") then
				local orig_sae = sae.setup_master

				sae.setup_master = function(self, unit, ctx, data, ...)
					local res = { orig_sae(self, unit, ctx, data, ...) }

					pcall(function()
						local own = (type(data) == "table" and data.owner_unit)
							or (type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.owner_unit)
						local p = unit_path_of(unit)

						if is_green_non_turret_path(p) then
							register_green_unit(unit, own, false)
						elseif is_red_stratagem_unit(unit) then
							BP.red_units[unit] = own or true
						end
					end)

					return unpack(res)
				end
				sae._hb_bp_area = true
			end

			for _, cname in ipairs({ "AirstrikeComponent", "StrafingrunComponent", "NapalmstrikeComponent", "ArtilleryComponent", "TargetedStrikeComponent" }) do
				local comp = rawget(_G, cname)

				if type(comp) == "table" and type(comp.setup_master) == "function" and not rawget(comp, "_hb_bp_red") then
					local orig_sm = comp.setup_master

					comp.setup_master = function(self, unit, ctx, data, ...)
						local res = { orig_sm(self, unit, ctx, data, ...) }

						pcall(function()
							local own = (type(data) == "table" and data.owner_unit)
								or (type(ctx) == "table" and type(ctx.state) == "table" and ctx.state.owner_unit)
							local p = unit_path_of(unit)

							if p:find("artillery_02") or p:find("smoke") then
								register_green_unit(unit, own, false)
							else
								BP.red_units[unit] = own or true
							end
						end)

						return unpack(res)
					end
					comp._hb_bp_red = true
				end
			end

			-- F) ExplosionManager.do_explosion：
			--    1. 若某些炮弹 Flow 未填 attacker_unit 而仅填 src_unit，自动补全 attacker_unit 便于 HealthComponent 识别红/绿战备；
			--    2. 轨道火力权限（perk_orbital_authority）：红色进攻战备爆炸内圈（center_radius）与外圈（blast_radius）半径同步 +15%；
			--    3. 标记 BP._in_explosion 防止爆炸的 angle_incidence=0 误触激光瞄准直射暴击加成。
			local em = rawget(_G, "ExplosionManager")

			if type(em) == "table" and type(em.do_explosion) == "function" and not rawget(em, "_hb_bp_expl") then
				local orig_ex = em.do_explosion

				em.do_explosion = function(self, src_unit, pos_box, expl_info, attacker_unit, owner_unit, col_filter, ...)
					if active() then
						if attacker_unit == nil and src_unit and Unit.alive(src_unit) then
							if BP.green_units[src_unit] or BP.turret_proj_owner_turret[src_unit] or is_red_stratagem_unit(src_unit) then
								attacker_unit = src_unit
							end
						end

						local red_u = (attacker_unit and Unit.alive(attacker_unit) and is_red_stratagem_unit(attacker_unit) and attacker_unit)
							or (src_unit and Unit.alive(src_unit) and is_red_stratagem_unit(src_unit) and src_unit)
							or nil

						if red_u and type(expl_info) == "table" then
							local red_own = (owner_unit and Unit.alive(owner_unit) and owner_unit)
								or (type(BP.red_units[red_u]) ~= "boolean" and BP.red_units[red_u] and Unit.alive(BP.red_units[red_u]) and BP.red_units[red_u])
								or nil

							if red_own and get_perk(red_own, game_state()) == "perk_orbital_authority" then
								local copied = shallow_copy(expl_info)

								if type(copied.blast_radius) == "number" and copied.blast_radius > 0 then
									copied.blast_radius = copied.blast_radius * 1.15
								end

								if type(copied.center_radius) == "number" and copied.center_radius > 0 then
									copied.center_radius = copied.center_radius * 1.15
								end

								expl_info = copied
							end
						end
					end

					local prev_in_ex = BP._in_explosion

					BP._in_explosion = true

					local ok, r1, r2, r3 = pcall(orig_ex, self, src_unit, pos_box, expl_info, attacker_unit, owner_unit, col_filter, ...)

					BP._in_explosion = prev_in_ex

					if not ok then
						error(r1)
					end

					return r1, r2, r3
				end
				em._hb_bp_expl = true
			end

			-- G) StratagemComponent.rpc_activate_stratagem 追踪蜜蜂无人机（uav_drone）归属：
			--    原版 network_object_settings 中 uav_drone 不携带 owner_unit，所有客机通过该 RPC 同步记录呼叫者，
			--    避免队友端无法识别小蜜蜂而把阵地核心误显示为 -25%
			local sc = rawget(_G, "StratagemComponent")

			if type(sc) == "table" and type(sc.rpc_activate_stratagem) == "function" and not rawget(sc, "_hb_bp_uav_rpc") then
				local orig_ras = sc.rpc_activate_stratagem

				sc.rpc_activate_stratagem = function(self, sender, pos, strat_id, upg, owner_unit, ...)
					pcall(function()
						if owner_unit and Unit.alive(owner_unit) and type(LoadoutSettings) == "table"
								and type(LoadoutSettings.get_upgraded_stratagem) == "function" then
							local sinfo = LoadoutSettings.get_upgraded_stratagem(strat_id, upg or 0)

							if type(sinfo) == "table" and type(sinfo.unit) == "string" and sinfo.unit:find("uav_drone") then
								local now = (Application and Application.time_since_launch and Application.time_since_launch()) or 0

								BP.recent_uav_owners[#BP.recent_uav_owners + 1] = {
									owner = owner_unit,
									t = now,
								}
							end
						end
					end)

					return orig_ras(self, sender, pos, strat_id, upg, owner_unit, ...)
				end
				sc._hb_bp_uav_rpc = true
			end
		end

		local function any_player_within(player_pos, pos, radius)
			if type(player_pos) ~= "table" or not pos then
				return false
			end

			local r = tonumber(radius) or 0

			if r <= 0 then
				return false
			end

			local r2 = r * r

			for _, ppos in pairs(player_pos) do
				if ppos then
					local dx = ppos.x - pos.x
					local dy = ppos.y - pos.y

					if dx * dx + dy * dy <= r2 then
						return true
					end
				end
			end

			return false
		end

		local function collect_active_defend_objective_positions(groups, player_pos, em)
			local out = {}

			if type(groups) ~= "table" then
				return out
			end

			local seen_obj = {}

			local function add_pos(u)
				if not u or seen_obj[u] or not Unit.alive(u) then
					return
				end

				seen_obj[u] = true

				local pos = safe_unit_pos(u)

				if pos then
					out[#out + 1] = pos
				end
			end

			-- 1) 保护火箭 / 有血量守卫目标（objective_defend_object：如发射台 gameobject_missile_ramp_01 + 火箭 gameobject_missile_01）
			local g_def = groups.objective_defend_object

			if type(g_def) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					local tbl = g_def[side]

					if type(tbl) == "table" then
						for u, ctx in pairs(tbl) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table" and st.mission_state == "pending"
									and (st.activated == true or st.defend_unit_spawned == true) then
								local du = st.defend_unit
								local tgt = (du and Unit.alive(du)) and du or u

								if EntityAux.has_component(tgt, "health") then
									local hst = safe_state(tgt, "health")

									if not (type(hst) == "table" and hst.is_dead) then
										add_pos(tgt)
									end
								else
									add_pos(tgt)
								end
							end
						end
					end
				end
			end

			-- 2) 含血量守卫子单位或自身有血量的互动阵地任务（objective_interact_object：如地质勘探钻机 gameobject_oildrill_01 等；不含人质）
			local g_int = groups.objective_interact_object

			if type(g_int) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					local tbl = g_int[side]

					if type(tbl) == "table" then
						for u, ctx in pairs(tbl) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table" and st.mission_state == "pending" then
								local added_sub = false

								if type(st.defend_units) == "table" and #st.defend_units > 0 then
									for i = 1, #st.defend_units do
										local du = st.defend_units[i]

										if du and Unit.alive(du) and EntityAux.has_component(du, "health") then
											local hst = safe_state(du, "health")

											if not (type(hst) == "table" and hst.is_dead) then
												add_pos(du)
												added_sub = true
											end
										end
									end
								end

								if not added_sub and EntityAux.has_component(u, "health") then
									local hst = safe_state(u, "health")
									local cur_stg = type(st.current_stage) == "table" and st.current_stage or nil
									local int_active = st.interacting_unit ~= nil
										or (tonumber(st.event_duration) or 0) > 0
										or (cur_stg and cur_stg.interact_type == "countdown")
										or (tonumber(st.current_stage_index) or 1) > 1

									if int_active and not (type(hst) == "table" and hst.is_dead) then
										add_pos(u)
									end
								end
							end
						end
					end
				end
			end

			-- 3) 护送装甲列车任务（objective_convoy：有独立血条 1500 HP；绝不包含人质/幸存者护送 objective_escort）
			local g_conv = groups.objective_convoy

			if type(g_conv) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					local tbl = g_conv[side]

					if type(tbl) == "table" then
						for u, ctx in pairs(tbl) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table" and st.mission_state == "pending"
									and st.enabled == false and EntityAux.has_component(u, "health") then
								local hst = safe_state(u, "health")

								if not (type(hst) == "table" and hst.is_dead) then
									add_pos(u)
								end
							end
						end
					end
				end
			end

			-- 4) 升旗 / 占领旗杆任务（objective_hold_object：mission_state=="pending" 且已开始升旗或有存活潜兵在占领半径内）
			local g_hold = groups.objective_hold_object

			if type(g_hold) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					local tbl = g_hold[side]

					if type(tbl) == "table" then
						for u, ctx in pairs(tbl) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table" and st.mission_state == "pending" then
								local hold_r = (type(st.current_stage) == "table" and tonumber(st.current_stage.hold_radius))
									or (type(ctx.settings) == "table" and type(ctx.settings.objective_info) == "table"
										and type(ctx.settings.objective_info.stages) == "table"
										and type(ctx.settings.objective_info.stages[st.current_stage_index or 1]) == "table"
										and tonumber(ctx.settings.objective_info.stages[st.current_stage_index or 1].hold_radius))
									or 12.0
								local upos = safe_unit_pos(u)
								local holding = (tonumber(st.percent_done) or 0) > 0
									or (tonumber(st.num_characters_in_radius) or 0) > 0
									or (upos and any_player_within(player_pos, upos, hold_r))

								if holding then
									add_pos(u)
								end
							end
						end
					end
				end
			end

			-- 5) 据点守卫 / 报复防守点（objective_fortify_object：兼容客机 slave 未设 mission_state，检查占点/守波次状态）
			local g_fort = groups.objective_fortify_object

			if type(g_fort) == "table" then
				local fort_comp = type(em) == "table" and type(em.components) == "table" and em.components.objective_fortify_object or nil
				local comp_obj_state = type(fort_comp) == "table" and type(fort_comp.objective) == "table" and fort_comp.objective.state or nil

				for _, side in ipairs({ "master", "slave" }) do
					local tbl = g_fort[side]

					if type(tbl) == "table" then
						for u, ctx in pairs(tbl) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table"
									and st.mission_state ~= "complete" and st.mission_state ~= "failed"
									and comp_obj_state ~= "complete" and comp_obj_state ~= "failed" then
								local done_waves = st.all_waves_spawned == true and (tonumber(st.num_enemies) or 0) == 0

								if not done_waves then
									local cap_r = tonumber(st.capture_radius) or 8.0
									local cap_t = tonumber(st.capture_time) or 0
									local cap_left = tonumber(st.capture_time_left)
									local upos = safe_unit_pos(u)
									local fort_active = (cap_left ~= nil and cap_left <= 0)
										or (tonumber(st.current_wave) or 0) > 0
										or st.player_in_radius == true
										or (tonumber(st.num_characters_in_radius) or 0) > 0
										or (cap_t > 0 and cap_left ~= nil and cap_left < cap_t)
										or (upos and any_player_within(player_pos, upos, cap_r))

									if fort_active then
										add_pos(u)
									end
								end
							end
						end
					end
				end
			end

			-- 6) 撤离点守卫（extract_beacon：已输入密码启动撤离倒计时守卫中；放弃或登机结束后 activated 归 false）
			local g_ext = groups.extract_beacon

			if type(g_ext) == "table" then
				for _, side in ipairs({ "master", "slave" }) do
					local tbl = g_ext[side]

					if type(tbl) == "table" then
						for u, ctx in pairs(tbl) do
							local st = type(ctx) == "table" and ctx.state

							if u and Unit.alive(u) and type(st) == "table" and st.activated == true and st.too_far_away ~= true then
								add_pos(u)
							end
						end
					end
				end
			end

			-- 说明：显式不收集 objective_escort（人质/幸存者护送）与 objective_destroy_object（敌方破坏目标）
			return out
		end

		local function sync_local_fortress_member_data(val_str)
			local want = val_str or ""

			if BP._last_fc_sync_str == want then
				return
			end

			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby
			local sl = rawget(_G, "SteamLobby")

			if type(lobby) == "table" and lobby.lobby and lobby.backend_type == "STEAM"
					and type(sl) == "table" and type(sl.set_member_data) == "function" then
				pcall(sl.set_member_data, lobby.lobby, "hb_fc", want)
				BP._last_fc_sync_str = want
			end
		end

		local function read_remote_fortress_member_data(player_go)
			if not player_go then
				return nil
			end

			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby
			local sl = rawget(_G, "SteamLobby")

			if type(lobby) ~= "table" or not lobby.lobby or lobby.backend_type ~= "STEAM"
					or type(sl) ~= "table" or type(sl.member_data) ~= "function" then
				return nil
			end

			local ok_o, peer = pcall(player_go.owner, player_go)

			if not ok_o or not peer then
				return nil
			end

			local ok_m, raw = pcall(sl.member_data, lobby.lobby, peer, "hb_fc")

			if not ok_m or type(raw) ~= "string" or raw == "" then
				return nil
			end

			local ok_i, slot_idx = pcall(BP._go_index, player_go)
			local first_val = nil

			for entry in raw:gmatch("[^,]+") do
				local s_idx, bit = entry:match("^(%d+):([01])$")

				if s_idx and bit then
					local bv = (bit == "1")

					if first_val == nil then
						first_val = bv
					end

					if ok_i and tonumber(s_idx) == tonumber(slot_idx) then
						return bv
					end
				end
			end

			return first_val
		end

		function BP.restore_fortress_runtime(state)
			if next(BP.mover_scale_saved) then
				for u in pairs(BP.mover_scale_saved) do
					if u and Unit.alive(u) and EntityAux.has_component(u, "mover") then
						local mst = EntityAux.state_master(u, "mover")

						if type(mst) == "table" then
							mst.velocity_scale = 1.0
						end
					end

					BP.mover_scale_saved[u] = nil
				end
			end

			if state and next(BP.turret_range_saved) then
				for tu in pairs(BP.turret_range_saved) do
					if tu and Unit.alive(tu) then
						apply_turret_range_mult(state, tu, 1.0)
					end

					BP.turret_range_saved[tu] = nil
				end
			end

			if next(BP.fortress_inf_units) then
				local inv_comp = type(state) == "table" and type(state.entity_manager) == "table"
					and type(state.entity_manager.components) == "table" and state.entity_manager.components.inventory or nil

				for u in pairs(BP.fortress_inf_units) do
					pcall(BP.restore_fortress_unlimited_turrets, u, state, inv_comp)
				end
			end

			if next(BP.driver_2x_units) then
				local inv_comp = type(state) == "table" and type(state.entity_manager) == "table"
					and type(state.entity_manager.components) == "table" and state.entity_manager.components.inventory or nil

				for u in pairs(BP.driver_2x_units) do
					pcall(BP.restore_driver_vehicle_2x, u, state, inv_comp)
				end
			end

			if next(BP.scav_cd_units) then
				for u in pairs(BP.scav_cd_units) do
					pcall(BP.restore_scavenger_cd, u, state)
				end
			end

			if next(BP.scav_regen_units) then
				for u in pairs(BP.scav_regen_units) do
					pcall(BP.restore_scavenger_regen, u, state)
				end
			end

			for u in pairs(BP.scav_active_units) do
				BP.scav_active_units[u] = nil
			end

			for wu in pairs(BP.rm_holster_timers) do
				BP.rm_holster_timers[wu] = nil
			end

			for u in pairs(BP.fortress_player) do
				BP.fortress_player[u] = nil
			end

			sync_local_fortress_member_data("")
		end

		local FORTRESS_SCAN_PAIRS = {
			{ "turret", true },
			{ "launcher_turret", true },
			{ "tesla", true },
			{ "mine", false },
			{ "minedrop", false },
			{ "distractor", false },
			{ "uav_drone", false },
			{ "spawn_area_effect", false },
		}
		local FORTRESS_SIDES = { "master", "slave" }

		function BP.update_fortress_core(state, dt)
			BP._was_active = true
			local em = type(state) == "table" and state.entity_manager
			local groups = type(em) == "table" and em.component_name_to_contexts

			-- 兜底扫描场上已存在的绿色战备实体（兼容联机客机、主机迁移、暂停地雷、铁丝网段及小蜜蜂无人机）
			if type(groups) == "table" then
				local now_t = (Application and Application.time_since_launch and Application.time_since_launch()) or 0

				for i = #BP.recent_uav_owners, 1, -1 do
					local r = BP.recent_uav_owners[i]

					if not r or not r.owner or not Unit.alive(r.owner) or (now_t - (tonumber(r.t) or 0)) > 15.0 then
						table.remove(BP.recent_uav_owners, i)
					end
				end

				for pi = 1, #FORTRESS_SCAN_PAIRS do
					local pair = FORTRESS_SCAN_PAIRS[pi]
					local grp = groups[pair[1]]

					if type(grp) == "table" then
						for si = 1, 2 do
							local tbl = grp[FORTRESS_SIDES[si]]

							if type(tbl) == "table" then
								for u, ctx in pairs(tbl) do
									if u and Unit.alive(u) and type(ctx) == "table" and type(ctx.state) == "table" then
										local st = ctx.state
										local own = st.owner_unit

										if pair[1] == "uav_drone" then
											if not BP.green_units[u] then
												if not own and #BP.recent_uav_owners > 0 then
													local rec = table.remove(BP.recent_uav_owners, 1)

													own = rec and rec.owner or nil
												end

												if own and Unit.alive(own) then
													register_green_unit(u, own, false, false)
												end
											end
										elseif pair[1] == "minedrop" then
											if own and not BP.green_units[u] then
												register_green_unit(u, own, false, false)
											end

											-- 将 minedrop 生成的铁丝网段（gameobject_barbwire_01）与每枚地雷同步登记到 green_units
											if own and type(st.mines) == "table" then
												for i = 1, #st.mines do
													local cu = st.mines[i]

													if cu and Unit.alive(cu) and not BP.green_units[cu] then
														register_green_unit(cu, own, false, EntityAux.has_component(cu, "mine"))
													end
												end
											end
										elseif not BP.green_units[u] then
											if pair[1] == "mine" then
												if st.is_stratagem and own then
													register_green_unit(u, own, false, true)
												end
											elseif pair[1] == "spawn_area_effect" then
												if own and is_green_non_turret_path(unit_path_of(u)) then
													register_green_unit(u, own, false, false)
												end
											elseif own then
												register_green_unit(u, own, pair[2], false)
											end
										end
									end
								end
							end
						end
					end
				end
			end

			-- 1) 收集所有存活潜兵位置、天赋与持久 player_go 映射
			local player_pos = {} -- unit -> Vector3
			local player_perk = {} -- unit -> perk_name
			local player_owned = {} -- unit -> bool
			local go_to_avatar = {} -- player_go -> alive avatar_unit
			local avatar_to_go = {} -- avatar_unit -> player_go

			local has_any_fortress = false
			for _, p in pairs(type(state) == "table" and state.players or {}) do
				local go = type(p) == "table" and p.player_go
				local unit = BP._any_avatar(go)

				if unit and Unit.alive(unit) and EntityAux.has_component(unit, "character") then
					local hst = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health")
					local alive_p = not (type(hst) == "table" and hst.is_dead)

					if go then
						go_to_avatar[go] = unit
						avatar_to_go[unit] = go
					end

					if alive_p then
						local okp, pos = pcall(Unit.world_position, unit, 0)

						if okp and pos then
							player_pos[unit] = pos
						end
					end

					local pk = get_perk(unit, state)
					player_perk[unit] = pk
					if pk == "perk_fortress_core" then
						has_any_fortress = true
					end

					local ok_o, own_f = pcall(go.owned, go)

					player_owned[unit] = (ok_o and own_f == true)
				end
			end

			-- 2) 更新所有绿色战备与归属潜兵的距离（<= 30m 判定）与防御塔射程倍率
			local owner_in_zone = {} -- player_unit -> true

			for gunit, ginfo in pairs(BP.green_units) do
				if not gunit or not Unit.alive(gunit) then
					BP.green_units[gunit] = nil
					BP.turret_range_saved[gunit] = nil
				else
					-- 补充记录持久 player_go；若原潜兵已阵亡重生，自动重新绑定到同一位玩家的新潜兵单位
					if ginfo.owner and avatar_to_go[ginfo.owner] then
						ginfo.owner_go = avatar_to_go[ginfo.owner]
					elseif ginfo.owner_go and go_to_avatar[ginfo.owner_go] and (not ginfo.owner or not Unit.alive(ginfo.owner)) then
						ginfo.owner = go_to_avatar[ginfo.owner_go]
					end

					local is_act = is_green_unit_active(gunit, ginfo)
					local own = ginfo.owner
					local opos = (own and Unit.alive(own)) and player_pos[own] or nil
					local in_r = false

					if is_act and opos then
						local gpos = safe_unit_pos(gunit)

						if gpos then
							local dx = gpos.x - opos.x
							local dy = gpos.y - opos.y

							if dx * dx + dy * dy <= FORTRESS_RADIUS2 then
								in_r = true
							end
						end
					end

					ginfo.in_range = in_r

					if in_r and own then
						owner_in_zone[own] = true
					end

					if ginfo.is_turret then
						local opk = own and player_perk[own] or nil

						if opk == "perk_fortress_core" then
							apply_turret_range_mult(state, gunit, in_r and 1.25 or 1.0)
						elseif BP.turret_range_saved[gunit] then
							apply_turret_range_mult(state, gunit, 1.0)
						end
					end
				end
			end

			-- 2B) 阵地核心：仅当有玩家装备阵地核心时扫描进行中的守卫目标
			if has_any_fortress then
				local defend_obj_positions = collect_active_defend_objective_positions(groups, player_pos, em)

				if #defend_obj_positions > 0 then
					for unit, pk in pairs(player_perk) do
						if pk == "perk_fortress_core" and not owner_in_zone[unit] and player_pos[unit] then
							local opos = player_pos[unit]

							for i = 1, #defend_obj_positions do
								local dpos = defend_obj_positions[i]
								local dx = dpos.x - opos.x
								local dy = dpos.y - opos.y

								if dx * dx + dy * dy <= FORTRESS_RADIUS2 then
									owner_in_zone[unit] = true

									break
								end
							end
						end
					end
				end
			end

			-- 清理死亡抛射物与挂点映射
			for pu in pairs(BP.turret_proj_owner_turret) do
				if not Unit.alive(pu) then
					BP.turret_proj_owner_turret[pu] = nil
				end
			end

			for wu in pairs(BP.weapon_proj_units) do
				if not Unit.alive(wu) then
					BP.weapon_proj_units[wu] = nil
				end
			end

			for cu, par in pairs(BP.turret_child_to_parent) do
				if not Unit.alive(cu) or not Unit.alive(par) then
					BP.turret_child_to_parent[cu] = nil
				end
			end

			for ru in pairs(BP.red_units) do
				if not Unit.alive(ru) then
					BP.red_units[ru] = nil
				end
			end

			-- 3) 更新每位潜兵的阵地核心 / 机动车驾驶证 / 拾荒者实时状态
			local seen_fp = {}
			local seen_dl = {}
			local seen_scav = {}
			local local_fc_entries = {}
			local inv_comp = type(em) == "table" and type(em.components) == "table" and em.components.inventory or nil

			for unit, pk in pairs(player_perk) do
				if pk == "perk_fortress_core" then
					pcall(BP.apply_fortress_unlimited_turrets, unit, state, inv_comp)
					local in_z = owner_in_zone[unit] == true

					if player_owned[unit] then
						local go = avatar_to_go[unit]
						local ok_i, s_idx = pcall(BP._go_index, go)

						local_fc_entries[#local_fc_entries + 1] = tostring((ok_i and tonumber(s_idx)) or 0) .. ":" .. (in_z and "1" or "0")
					else
						local synced_z = read_remote_fortress_member_data(avatar_to_go[unit])

						if synced_z ~= nil then
							in_z = synced_z
						end
					end

					BP.fortress_player[unit] = { in_zone = in_z }
					seen_fp[unit] = true

					if player_owned[unit] and EntityAux.has_component(unit, "mover") then
						local mst = EntityAux.state_master(unit, "mover")

						if type(mst) == "table" then
							mst.velocity_scale = in_z and 1.05 or 0.90
							BP.mover_scale_saved[unit] = true
						end
					end
				elseif pk == "perk_driver_license" then
					pcall(BP.apply_driver_vehicle_2x, unit, state, inv_comp)
					seen_dl[unit] = true

					if BP.mover_scale_saved[unit] then
						if player_owned[unit] and EntityAux.has_component(unit, "mover") then
							local mst = EntityAux.state_master(unit, "mover")

							if type(mst) == "table" then
								mst.velocity_scale = 1.0
							end
						end

						BP.mover_scale_saved[unit] = nil
					end
				elseif pk == "perk_scavenger" then
					BP.scav_active_units[unit] = true
					seen_scav[unit] = true

					if player_owned[unit] then
						pcall(BP.apply_scavenger_cd, unit, state)
						pcall(BP.apply_scavenger_regen, unit, state)

						if EntityAux.has_component(unit, "mover") then
							local mst = EntityAux.state_master(unit, "mover")

							if type(mst) == "table" then
								mst.velocity_scale = BP.get_scavenger_speed_mult(unit, state)
								BP.mover_scale_saved[unit] = true
							end
						end
					end
				elseif BP.mover_scale_saved[unit] then
					if player_owned[unit] and EntityAux.has_component(unit, "mover") then
						local mst = EntityAux.state_master(unit, "mover")

						if type(mst) == "table" then
							mst.velocity_scale = 1.0
						end
					end

					BP.mover_scale_saved[unit] = nil
				end
			end

			table.sort(local_fc_entries)
			sync_local_fortress_member_data(table.concat(local_fc_entries, ","))

			for u in pairs(BP.fortress_player) do
				if not seen_fp[u] then
					BP.fortress_player[u] = nil
				end
			end

			for u in pairs(BP.fortress_inf_units) do
				if not seen_fp[u] then
					pcall(BP.restore_fortress_unlimited_turrets, u, state, inv_comp)
				end
			end

			for u in pairs(BP.driver_2x_units) do
				if not seen_dl[u] then
					pcall(BP.restore_driver_vehicle_2x, u, state, inv_comp)
				end
			end

			for u in pairs(BP.scav_cd_units) do
				if not seen_scav[u] then
					pcall(BP.restore_scavenger_cd, u, state)
				end
			end

			for u in pairs(BP.scav_regen_units) do
				if not seen_scav[u] then
					pcall(BP.restore_scavenger_regen, u, state)
				end
			end

			for u in pairs(BP.scav_active_units) do
				if not seen_scav[u] then
					BP.scav_active_units[u] = nil
				end
			end
		end
	end

	-- ----------------------------------------------------------------------
	-- 跨局状态清理：清空全部以 Unit（lightuserdata）为键的局内缓存表，
	-- 防止退回主菜单销毁 game_world 后残留旧世界悬空指针，下局调用 Unit.alive 崩溃。
	-- ----------------------------------------------------------------------
	local function clear_table(t)
		if type(t) ~= "table" then
			return
		end

		for k in pairs(t) do
			t[k] = nil
		end
	end

	function BP.clear_match_state()
		BP.sync_mysterious_targeting(game_state(), false)
		clear_table(patched_weapons)
		clear_table(laser_marked)
		clear_table(driver_saved)
		clear_table(BP.veh_reloads)
		clear_table(BP.mysterious)
		clear_table(BP.strat_rpc_cd)
		clear_table(BP.green_units)
		clear_table(BP.red_units)
		clear_table(BP.weapon_proj_units)
		clear_table(BP.fortress_player)
		clear_table(BP.fortress_inf_units)
		clear_table(BP.driver_2x_units)
		clear_table(BP.scav_cd_units)
		clear_table(BP.scav_regen_units)
		clear_table(BP.scav_active_units)
		clear_table(BP.rm_holster_timers)
		clear_table(BP._rm_holster_seen)
		clear_table(BP.turret_range_saved)
		clear_table(BP.turret_proj_owner_turret)
		clear_table(BP.turret_child_to_parent)
		clear_table(BP.mover_scale_saved)
		clear_table(BP.recent_uav_owners)
		clear_table(BP.support_weapon_units)
		clear_table(BP.heavy_armor_units)
		clear_table(BP.picked_sample_units)
		BP._last_fc_sync_str = nil
		BP.match_samples = 0
		BP._in_explosion = nil
		BP._dmg_mult_target = nil
		BP._dmg_mult_val = nil
		BP._ninja_hit_target = nil
		BP._ninja_hit_owner = nil
		BP._launching_turret_unit = nil
		BP._launching_weapon_unit = nil
		laser_scan_cd = 0
	end

	local function hook_state_game_exit()
		local sg = rawget(_G, "StateGame")

		if type(sg) ~= "table" or type(sg.on_exit) ~= "function" or rawget(sg, "_hb_bp_exit") then
			return
		end

		local orig_exit = sg.on_exit

		sg.on_exit = function(self, ...)
			pcall(BP.clear_match_state)

			local res = { orig_exit(self, ...) }

			BP._last_game_state = nil
			pcall(BP.clear_match_state)

			return unpack(res)
		end
		sg._hb_bp_exit = true
	end

	-- 局内关 HellBox 或进试炼场时还原驾驶证载具加速与激光瞄准武器射程/暴击
	local function restore_driver_boosts(state)
		if type(state) == "table" and next(driver_saved) then
			for vunit, rec in pairs(driver_saved) do
				if vunit and Unit.alive(vunit) and type(rec) == "table" and rec.active then
					local vctx = master_ctx(state, "vehicle", vunit)

					if vctx then
						pcall(apply_driver_boost, vunit, vctx, false)
					end
				end
			end
		end

		clear_table(BP.veh_reloads)
	end

	local function restore_patched_weapons(state)
		if type(state) ~= "table" or not next(patched_weapons) then
			return
		end

		local em = state.entity_manager

		for wunit, rec in pairs(patched_weapons) do
			if wunit and Unit.alive(wunit) and type(rec) == "table" and rec.perk_key ~= nil then
				local cname, ctx = get_weapon_comp(state, wunit)

				if ctx and type(ctx.state) == "table" then
					if rec.base_settings ~= nil then
						ctx.settings = rec.base_settings
					end

					if rec.base_wi ~= nil then
						ctx.state.weapon_info = rec.base_wi
					end

					local in_reload = (ctx.state.is_reloading == true) or ((tonumber(ctx.state.reload_time) or -1) > 0)

					if not in_reload and type(rec.base_state_rd) == "number" then
						ctx.state.reload_duration = rec.base_state_rd
					end

					local sctx = slave_ctx(state, cname, wunit)

					if sctx and type(sctx.state) == "table" then
						local sst = sctx.state
						local comp = em and em.components and em.components[cname]

						if rec.base_wi ~= nil then
							sst.weapon_info = rec.base_wi
						end

						if cname == "firearm" then
							pcall(EntityAux.queue_command_slave, wunit, "firearm", "reset_range_multiplier")

							if comp and type(comp.remake_raycast) == "function" then
								pcall(comp.remake_raycast, comp, wunit, sctx)
							end
						elseif cname == "beamweapon" then
							if type(rec.base_range) == "number" then
								sst.range = rec.base_range
							end

							if comp and comp.world_proxy and type(WeaponUtility) == "table"
									and type(WeaponUtility.shoot_beam_callback) == "function" then
								pcall(function()
									local world = comp.world_proxy:get_world()
									local pw = World.physics_world(world)
									local gl = comp.creation_context and comp.creation_context.generated_level
									local marksman = gl and gl.provinggrounds_params and gl.provinggrounds_params.sub_modifier == "marksman" or false
									local cb = WeaponUtility.shoot_beam_callback(wunit, sctx, comp, sst.ray_source_offset, EntityAux.owned(wunit), rec.base_wi, nil, nil, marksman)

									sst.raycast_slave = PhysicsWorld.make_raycast(pw, cb, "all", "collision_filter", "damage_ray")
								end)
							end
						end
					end
				end

				rec.perk_key = nil
			end
		end
	end

	-- ----------------------------------------------------------------------
	-- 主循环接入 WorldManager.update
	-- ----------------------------------------------------------------------
	local function tick(dt)
		local d = (type(dt) == "number" and dt > 0 and dt < 0.5) and dt or (1 / 60)
		local st = game_state()
		local st_changed = (st ~= BP._last_game_state)

		BP._hook_acc = (BP._hook_acc or 1.0) + d
		if st_changed or BP._hook_acc >= 1.0 then
			BP._hook_acc = 0
			hook_state_game_exit()
			hook_heavy_armor_and_melee()
			hook_precision_call_in()
			hook_rm_stratagem_drops()
			hook_vehicle_reload_fire_lock()
			hook_vehicle_reload_hud()
			hook_mysterious_damage_and_hud()
			BP.hook_new_perks()
		end

		if st_changed then
			BP.clear_match_state()
			BP._last_game_state = st
			BP._fortress_acc = 0.1
		end

		if not active() or not st or (st.provinggrounds_seed and st.provinggrounds_seed ~= 0) then
			if BP._was_active ~= false then
				BP._was_active = false
				BP.sync_mysterious_targeting(st, false)
				clear_table(BP.mysterious)
				pcall(BP.publish_mysterious, {})
				clear_table(laser_marked)
				if st and type(BP.restore_fortress_runtime) == "function" then
					BP.restore_fortress_runtime(st)
				end
				for hu in pairs(BP.heavy_armor_units) do
					if hu and Unit.alive(hu) then
						apply_heavy_armor_speed(hu, false)
					end
					BP.heavy_armor_units[hu] = nil
				end
				restore_driver_boosts(st)
				restore_patched_weapons(st)
			end

			return
		end

		BP._was_active = true
		update_laser_priority_targets(st, d)
		update_vehicles_and_reloads(st, d)
		if type(BP.update_rm_holster_autoreload) == "function" then
			BP.update_rm_holster_autoreload(st, d)
		end
		update_mysterious(st, d)
		BP.sync_mysterious_targeting(st, true)
		BP._fortress_acc = (BP._fortress_acc or 0.1) + d
		if BP._fortress_acc >= 0.1 then
			local fd = BP._fortress_acc
			BP._fortress_acc = 0
			BP.update_fortress_core(st, fd)
		end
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
