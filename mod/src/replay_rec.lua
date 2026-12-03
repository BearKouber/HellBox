-- [replay rec v1] 方案 A 游戏内高精度 3D 回放采集探针（2026-11-27，replay 分支）。
-- 仅在录制开启时采集（发行版 / 录制器核心由 HellBoxRecGate.active 门控，平时零开销；自用版可随 ai_bridge/ai_mech 一起采集）。
-- 独立共享内存表 ReplayRecMod.t，不占用 ai_bridge.lua 的 60-upvalue 配额，也不破坏 ai_mech.lua VERSION=1 兼容。
-- 单位编号与 AIBridge.unit_ids 完全共享（同一单位三张表编号 1:1 严格一致）。
--
-- 采集内容：
--   1. 玩家元数据：真实 UTF-8 昵称（player_go:get("name")）、外观 6 件套索引、当前乘坐载具与座位号
--   2. 载具与炮台（VehicleComponent / TurretComponent / LauncherTurretComponent）：坐标、车身角、独立炮塔角、血量
--   3. 飞行中 3D 抛射物与持续危害区（ThrowableComponent / HomingComponent / SpawnAreaEffectComponent）
--   4. 场景道具（战备信标红/蓝与倒计时、空投仓下落高度 z、撤离信标与倒计时）
--   5. 精确 6DoF 镜头（ground_position + exact CameraManager.position + follow_spin/angle/distance）
--   6. 零降频精确事件环（512 槽 × 14 格）：
--      - 1 ANIM      怪物与潜兵真实动画事件（EnemyComponent/CharacterComponent command_slave + rpc_animation_event）
--      - 2 TRACER    全量原生实弹弹道（EffectManager.spawn_tracer，含敌我双方与跳弹）
--      - 3 EXPLOSION 全量原生爆炸（ExplosionManager.do_explosion，含真实 info.effect 与 info.audio）
--      - 4 SOUND     白名单节流 3D 音效（TimpaniWorld.trigger_event）
--      - 5 KILLFEED  结构化死因/击杀/倒地/拉起归因（精准区分队友友伤/空投仓砸死/载具碾压/具体怪物）
--      - 6 PARTICLE  白名单关键粒子（毒池/火墙/护盾/血花等）
do
	local VERSION = 1
	local H = 32
	local MAX_PLAYERS, PMF = 8, 10
	local MAX_VEH, VF = 16, 10
	local MAX_PROJ, PJF = 32, 8
	local MAX_PROPS, PPF = 24, 9
	local MAX_EV, EVF = 512, 14
	local MAX_STRINGS, SL = 512, 64
	local ERR_LEN = 200

	local PM0 = H + 1
	local V0 = PM0 + MAX_PLAYERS * PMF
	local PJ0 = V0 + MAX_VEH * VF
	local PP0 = PJ0 + MAX_PROJ * PJF
	local EV0 = PP0 + MAX_PROPS * PPF
	local S0 = EV0 + MAX_EV * EVF
	local ERR0 = S0 + MAX_STRINGS * SL
	local TOTAL_N = ERR0 + ERR_LEN
	local MAX_ERRORS = 50
	local EMPTY = {}

	local B = ReplayRecMod or {}
	ReplayRecMod = B

	if not B.t or B.t[5] ~= VERSION then
		local t = {}
		for i = 1, TOTAL_N do t[i] = 0 end
		t[1] = tonumber("51827364.5")
		t[2] = tonumber("-414159.25")
		t[3] = tonumber("3718.125")
		t[4] = tonumber("5294967296.625")
		t[5] = VERSION
		B.t = t
		B.strings = {}
		B.nstrings = 0
		B.frame = 0
		B.time = 0
		B.errors = 0
		B.hook_errors = 0
		B.ev_seq = 0
		B.wrapped = {}
		B.hooked = {}
		B.own_ids = {}
		B.next_own_id = 2000000
		B.unit_path_cache = {}
		B.snd_last = {}
		B.fx_last = {}
		B.kf_dedup = {}
		B.nkf = 0
		B.prev_dn = {}
		B.pnames = {}
	end

	local t = B.t
	local call = pcall or function(f, ...) return true, f(...) end
	local seen = {}

	local function is_rec_active()
		local rg = rawget(_G, "HellBoxRecGate")
		if rg ~= nil and rg.active == false then
			return false
		end
		return B.errors < MAX_ERRORS
	end

	local function num(v, d)
		if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
			return v
		end
		return d or 0
	end

	local function write_err(s)
		s = tostring(s)
		local n = math.min(#s, ERR_LEN - 1)
		for i = 1, n do t[ERR0 + i] = string.byte(s, i) end
		t[ERR0] = n
	end

	local function hook_error(where, err)
		B.hook_errors = B.hook_errors + 1
		t[12] = B.hook_errors
		local msg = where .. ": " .. tostring(err)
		if B.errors == 0 then write_err(msg) end
		if B.hook_errors <= 5 then
			local hlog = rawget(_G, "HellBoxLog")
			if type(hlog) == "function" then call(hlog, "ERROR", "replay_rec", msg) end
		end
	end

	local function sid(s)
		if s == nil or s == "" then return -1 end
		s = tostring(s)
		local id = B.strings[s]
		if id then return id end
		if B.nstrings >= MAX_STRINGS then return -2 end
		id = B.nstrings
		local base = S0 + id * SL
		local n = math.min(#s, SL - 1)
		for i = 1, n do t[base + i] = string.byte(s, i) end
		t[base] = n
		B.strings[s] = id
		B.nstrings = id + 1
		t[13] = B.nstrings
		return id
	end

	local function uid(u)
		if u == nil then return -1 end
		local ab = rawget(_G, "AIBridge")
		if ab and ab.unit_ids and ab.next_unit_id then
			local id = ab.unit_ids[u]
			if not id then
				id = ab.next_unit_id
				ab.next_unit_id = id + 1
				ab.unit_ids[u] = id
				ab.n_unit_ids = (ab.n_unit_ids or 0) + 1
			end
			return id
		end
		local id = B.own_ids[u]
		if not id then
			id = B.next_own_id
			B.next_own_id = id + 1
			B.own_ids[u] = id
		end
		return id
	end

	local function is_unit_alive(u)
		return u ~= nil and Unit.alive(u)
	end

	local function kind_of(u)
		if not is_unit_alive(u) then return 0 end
		if EntityAux.has_component(u, "character") then return 1 end
		if EntityAux.has_component(u, "enemy") then return 2 end
		if EntityAux.has_component(u, "hellpod") then return 3 end
		if EntityAux.has_component(u, "vehicle") then return 4 end
		return 0
	end

	local function enemy_type_of(u)
		local ok, s = call(LuaSettingsManager.get_settings_by_unit, LuaSettingsManager, u)
		local info = ok and type(s) == "table" and s.enemy_info
		return info and (info.name or info.enemy_type) or nil
	end

	-- 已知载具 / 抛射物 / 道具的单位路径候选（通过 Unit.is_a 精准识别，按 Unit.name_hash 缓存 O(1)）
	local KNOWN_UNIT_PATHS = {
		-- 载具与炮台
		"gameobjects/gameobject_mechsuit_01",
		"gameobjects/gameobject_mechsuit_02",
		"gameobjects/gameobject_mechsuit_03",
		"gameobjects/gameobject_infantryvehicle",
		"gameobjects/gameobject_infantryvehicle_cannon",
		"gameobjects/gameobject_bike_01",
		"gameobjects/gameobject_tankdestroyer_01",
		"gameobjects/gameobject_mannable_turret_01",
		"gameobjects/gameobject_hellpod_minigun_turret",
		"gameobjects/gameobject_hellpod_railcannon_turret",
		"gameobjects/gameobject_hellpod_grenade_turret",
		"gameobjects/gameobject_hellpod_tesla_01",
		-- 抛射物（手雷、M-25 迫击炮弹、导弹、C4）
		"equipment/equipment_impact_grenade_toxic",
		"equipment/equipment_impact_grenade_01",
		"equipment/equipment_impact_grenade_02",
		"equipment/equipment_impact_grenade_03",
		"equipment/equipment_impact_grenade_incendiary",
		"equipment/equipment_grenade_01",
		"equipment/equipment_grenade_incendiary",
		"equipment/equipment_grenade_smoke",
		"equipment/equipment_grenade_stun",
		"equipment/equipment_satchelcharge_01",
		"equipment/equipment_satchelcharge_02",
		"gameobjects/gameobject_homing_missile_01",
		"gameobjects/gameobject_homing_missile_02",
		"gameobjects/gameobject_homing_missile_anti_tank",
		"gameobjects/gameobject_homing_missile_mech",
		"gameobjects/gameobject_airsupport_missile",
		"characters/cyborg_soldier/cyborg_soldier_grenade",
		"characters/cyborg_boss/cyborg_boss_grenade",
		"characters/bug_boss/poison_booger",
		"characters/illuminate_apprentice/illuminate_apprentice_bomb",
		"characters/illuminate_illusionist/illuminate_illusionist_bomb",
		"characters/illuminate_illusionist/illuminate_councilmember_bomb",
		-- 持续危害区
		"gameobjects/gameobject_toxic_area",
		"gameobjects/gameobject_napalm_area",
		"gameobjects/gameobject_flamethrower_napalm_area",
		"gameobjects/gameobject_flamepistol_napalm_area",
		"gameobjects/gameobject_static_field",
		"gameobjects/gameobject_smoke_area",
		"gameobjects/gameobject_lava_area",
		-- 道具（空投仓、信标）
		"gameobjects/gameobject_hellpod",
		"gameobjects/gameobject_hellpod_extraction_beacon",
		"gameobjects/gameobject_hellpod_hellbomb",
		"gameobjects/gameobject_hellpod_distractor_01",
		"gameobjects/gameobject_hellpod_emergency_beacon_01",
		"gameobjects/gameobject_oildrill_beacon",
		"gameobjects/flare_01",
	}

	B.hooked = B.hooked or {}

	local function race_online(race)
		if not race then return true end
		local pm = rawget(_G, "Boot") and Boot.package_manager
		if not pm or not pm.is_package_online then return false end
		local ok, on = call(pm.is_package_online, pm, "resource_packages/race_" .. race)
		return ok and on == true
	end

	local function path_race(path)
		if string.sub(path, 1, 15) == "characters/bug_" then return "bugs" end
		if string.sub(path, 1, 18) == "characters/cyborg_" then return "cyborgs" end
		if string.sub(path, 1, 22) == "characters/illuminate_" then return "illuminates" end
		return nil
	end

	local function unit_path_of(u)
		if not is_unit_alive(u) then return nil end
		local okh, nh = call(Unit.name_hash, u)
		if okh and nh then
			local cached = B.unit_path_cache[nh]
			if cached ~= nil then return cached ~= false and cached or nil end
			for i = 1, #KNOWN_UNIT_PATHS do
				local path = KNOWN_UNIT_PATHS[i]
				if race_online(path_race(path)) then
					local oka, matched = call(Unit.is_a, u, path)
					if oka and matched then
						B.unit_path_cache[nh] = path
						return path
					end
				end
			end
			-- 尝试从 LuaSettingsManager 获取简名兜底
			local oks, st = call(LuaSettingsManager.get_settings_by_unit, LuaSettingsManager, u)
			if oks and type(st) == "table" then
				local hint = (st.hud_info and st.hud_info.weapon_icon)
					or (st.enemy_info and (st.enemy_info.name or st.enemy_info.enemy_type))
					or (st.vehicle_info and st.vehicle_info.vehicle_type)
				if hint then
					B.unit_path_cache[nh] = hint
					return hint
				end
			end
			B.unit_path_cache[nh] = false
		end
		return nil
	end

	local function push_ev(kind, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13)
		B.ev_seq = B.ev_seq + 1
		local base = EV0 + ((B.ev_seq - 1) % MAX_EV) * EVF
		t[base + 1] = B.time
		t[base + 2] = kind
		t[base + 3] = num(a3, 0)
		t[base + 4] = num(a4, 0)
		t[base + 5] = num(a5, 0)
		t[base + 6] = num(a6, 0)
		t[base + 7] = num(a7, 0)
		t[base + 8] = num(a8, 0)
		t[base + 9] = num(a9, 0)
		t[base + 10] = num(a10, 0)
		t[base + 11] = num(a11, 0)
		t[base + 12] = num(a12, 0)
		t[base + 13] = num(a13, 0)
		t[base] = B.ev_seq
		t[14] = B.ev_seq
	end

	-- 过滤高频基础移动循环动画，只录真实离散动作（攻击/扑咬/开火/挥刀/换弹/翻滚/受击/死亡/打字/拉人）
	local IGNORE_ANIM = {
		walk = true, jog = true, run = true,
		idle_lower = true, idle_upper = true, idle = true,
		legs_turn_left = true, legs_turn_right = true,
		crawl_stop = true, no_animation = true, no_animation_fullbody = true,
	}

	local function on_anim(u, is_enemy, ev_name)
		if not is_rec_active() then return end
		if type(ev_name) ~= "string" or ev_name == "" or IGNORE_ANIM[ev_name] then return end
		if not is_unit_alive(u) then return end
		push_ev(1, uid(u), is_enemy and 1 or 0, sid(ev_name))
	end

	local function on_esm_anim(u, ev_name)
		if not is_rec_active() then return end
		if type(ev_name) ~= "string" or ev_name == "" or IGNORE_ANIM[ev_name] then return end
		if not is_unit_alive(u) or not EntityAux.has_component(u, "enemy") then return end
		push_ev(1, uid(u), 1, sid(ev_name))
	end

	local function on_tracer(tracer_type, s_pos, h_pos, bounce)
		if not is_rec_active() or not s_pos or not h_pos then return end
		push_ev(2, sid(tracer_type), s_pos.x, s_pos.y, s_pos.z, h_pos.x, h_pos.y, h_pos.z, bounce and 1 or 0)
	end

	local function on_expl(boxed, info, owner)
		if not is_rec_active() or not boxed then return end
		local p = Vector3Aux.unbox(boxed)
		local inf = info or EMPTY
		push_ev(
			3,
			owner and uid(owner) or -1,
			kind_of(owner),
			p.x, p.y, p.z,
			num(inf.blast_radius, 3.0),
			sid(inf.effect),
			sid(inf.audio)
		)
	end

	local function player_name_of(u)
		if not u then return "" end
		local id = uid(u)
		if B.pnames[id] then return B.pnames[id] end
		return ""
	end

	local function refresh_player_names()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and sm:get_current_state()
		local players = type(st) == "table" and st.players
		if type(players) ~= "table" then return end
		for _, p in pairs(players) do
			if type(p) == "table" then
				local go = p.player_go
				if go and type(go.get) == "function" then
					local oka, av = call(go.get, go, "avatar_unit")
					if oka and av and Unit.alive(av) then
						local okn, nm = call(go.get, go, "name")
						if okn and type(nm) == "string" and nm ~= "" then
							B.pnames[uid(av)] = nm
						end
					end
				end
			end
		end
	end

	local function resolve_source_name(attacker, owner, damage_type)
		local ap = attacker and unit_path_of(attacker)
		if ap then return ap end
		if owner and Unit.alive(owner) and EntityAux.has_component(owner, "character") then
			local cs = EntityAux.state(owner, "character")
			local w = cs and (cs.current_weapon or (cs.inventory_state and cs.inventory_state.current_weapon))
			if w and Unit.alive(w) then
				local ok, up = call(LoadoutSettings.get_upgraded_settings, w)
				local ic = ok and type(up) == "table" and up.hud_info and up.hud_info.weapon_icon
				if ic then return ic end
			end
		end
		return damage_type or ""
	end

	local function on_player_killfeed(unit, ent, arg)
		if not is_rec_active() then return end
		local s = (ent or EMPTY).state or EMPTY
		if not (num(s.hitpoints_real, 1) <= num(s.constitution, 0)) then return end
		if kind_of(unit) ~= 1 then return end

		local last = B.kf_dedup[unit]
		if last and B.time - last < 2.0 then return end
		if B.nkf > 500 then B.kf_dedup, B.nkf = {}, 0 end
		B.kf_dedup[unit] = B.time
		B.nkf = B.nkf + 1

		local vid = uid(unit)
		local vname = player_name_of(unit)
		local owner = arg and arg.owner_unit
		local attacker = arg and arg.attacker_unit
		local dmg = arg and arg.damage_type or ""

		local kkind = 0
		local kid = -1
		local kname = ""
		local src = ""
		local kflags = 0

		if arg == nil then
			kflags = kflags + 4 -- fell
			src = "fall"
		else
			local ak = kind_of(attacker)
			local ok_ = kind_of(owner)
			if ak == 3 then
				kkind = 3 -- hellpod crush!
				kid = owner and uid(owner) or -1
				kname = (ok_ == 1 and player_name_of(owner)) or "Hellpod"
				src = "hellpod"
				if ok_ == 1 and owner ~= unit then kflags = kflags + 1 end
			elseif ak == 4 then
				kkind = 4 -- vehicle crush
				kid = owner and uid(owner) or uid(attacker)
				kname = (ok_ == 1 and player_name_of(owner)) or (unit_path_of(attacker) or "Vehicle")
				src = unit_path_of(attacker) or "vehicle"
				if ok_ == 1 and owner ~= unit then kflags = kflags + 1 end
			elseif ok_ == 1 then
				kkind = 2 -- player
				kid = uid(owner)
				kname = player_name_of(owner)
				src = resolve_source_name(attacker, owner, dmg)
				if owner == unit then
					kflags = kflags + 2 -- self
				else
					kflags = kflags + 1 -- friendly fire / teamkill
				end
			elseif ok_ == 2 then
				kkind = 1 -- enemy
				kid = uid(owner)
				kname = enemy_type_of(owner) or "enemy"
				src = resolve_source_name(attacker, owner, dmg)
			else
				kkind = 0
				src = resolve_source_name(attacker, owner, dmg)
			end
		end

		-- kind=5 KILLFEED: +3 kf_kind(1=dead,2=downed,3=up) +4 victim_uid +5 killer_uid +6 killer_kind
		-- +7 vname_sid +8 kname_sid +9 src_sid +10 kflags
		push_ev(5, 1, vid, kid, kkind, sid(vname), sid(kname), sid(src), kflags)
	end

	-- ---------- 安装钩子（每个钩子严格只安装一次，仅挂纯 Lua 类方法，不碰 C++ 引擎全局表） ----------
	local function install_hooks()
		local bits = 0

		-- 1. EntityStateMachine.animation_event（本机/房主怪物全部真实动作）
		local esm = rawget(_G, "EntityStateMachine")
		if not B.hooked.esm_anim and esm and esm.animation_event then
			B.hooked.esm_anim = true
			local orig = esm.animation_event
			esm.animation_event = function(unit, ev_name, ...)
				if unit and type(ev_name) == "string" then
					call(on_esm_anim, unit, ev_name)
				end
				return orig(unit, ev_name, ...)
			end
		end
		if B.hooked.esm_anim then bits = bits + 1 end

		-- 2. EnemyComponent.rpc_animation_event & command_slave（联机客机怪物动作）
		local ec = rawget(_G, "EnemyComponent")
		if not B.hooked.en_cs and ec and ec.command_slave then
			B.hooked.en_cs = true
			local orig = ec.command_slave
			ec.command_slave = function(self, unit, ent, cmd, arg, ...)
				if cmd == "animation_event" and type(arg) == "string" then
					call(on_anim, unit, true, arg)
				elseif cmd == "timed_animation_event" and type(arg) == "table" and type(arg.name) == "string" then
					call(on_anim, unit, true, arg.name)
				end
				return orig(self, unit, ent, cmd, arg, ...)
			end
		end
		if not B.hooked.en_rpc and ec and ec.rpc_animation_event then
			B.hooked.en_rpc = true
			local orig = ec.rpc_animation_event
			ec.rpc_animation_event = function(self, sender, unit, ev_name, ...)
				call(on_anim, unit, true, ev_name)
				return orig(self, sender, unit, ev_name, ...)
			end
		end
		if B.hooked.en_rpc then bits = bits + 2 end

		-- 3. CharacterStateMachine.animation_event（本机潜兵全部真实动作：换弹/近战/翻滚/扔雷/打字/拉人）
		local csm = rawget(_G, "CharacterStateMachine")
		if not B.hooked.csm_anim and csm and csm.animation_event then
			B.hooked.csm_anim = true
			local orig = csm.animation_event
			csm.animation_event = function(unit, ev_name, ...)
				call(on_anim, unit, false, ev_name)
				return orig(unit, ev_name, ...)
			end
		end
		if B.hooked.csm_anim then bits = bits + 4 end

		-- 4. CharacterComponent.command_slave & rpc_animation_event（联机队友潜兵动作）
		local cc = rawget(_G, "CharacterComponent")
		if not B.hooked.ch_cs and cc and cc.command_slave then
			B.hooked.ch_cs = true
			local orig = cc.command_slave
			cc.command_slave = function(self, unit, ent, cmd, arg, ...)
				if cmd == "animation_event" and type(arg) == "string" then
					call(on_anim, unit, false, arg)
				end
				return orig(self, unit, ent, cmd, arg, ...)
			end
		end
		if not B.hooked.ch_rpc and cc and cc.rpc_animation_event then
			B.hooked.ch_rpc = true
			local orig = cc.rpc_animation_event
			cc.rpc_animation_event = function(self, sender, unit, ev_name, ...)
				call(on_anim, unit, false, ev_name)
				return orig(self, sender, unit, ev_name, ...)
			end
		end
		if B.hooked.ch_rpc then bits = bits + 8 end

		-- 5. EffectManager.spawn_tracer（全量敌我实弹弹道）
		local emg = rawget(_G, "EffectManager")
		if not B.hooked.tracer and emg and emg.spawn_tracer then
			B.hooked.tracer = true
			local orig = emg.spawn_tracer
			emg.spawn_tracer = function(self, tracer_type, s_pos, h_pos, bounce, ...)
				local ok, err = call(on_tracer, tracer_type, s_pos, h_pos, bounce)
				if not ok then hook_error("tracer", err) end
				return orig(self, tracer_type, s_pos, h_pos, bounce, ...)
			end
		end
		if B.hooked.tracer then bits = bits + 16 end

		-- 6. ExplosionManager.do_explosion（真实特效名与音效名，绝不重复套娃）
		local xm = rawget(_G, "ExplosionManager")
		if not B.hooked.expl and xm and xm.do_explosion then
			B.hooked.expl = true
			local orig = xm.do_explosion
			xm.do_explosion = function(self, unit, boxed, info, proj, owner, ...)
				local ok, err = call(on_expl, boxed, info, owner)
				if not ok then hook_error("expl", err) end
				return orig(self, unit, boxed, info, proj, owner, ...)
			end
		end
		if B.hooked.expl then bits = bits + 32 end

		-- 7. HealthComponent.update_stats（结构化死因播报，绝不重复套娃）
		-- 注：不挂 C++ 全局表 TimpaniWorld.trigger_event（Bitsquid lightuserdata 类型断言不可被 pcall 捕获）；
		-- 爆炸音效已由 ExplosionManager.do_explosion 纯 Lua 采集，枪声/空投音效由回放端按弹道与空投事件触发。
		local hc = rawget(_G, "HealthComponent")
		if not B.hooked.kf and hc and hc.update_stats then
			B.hooked.kf = true
			local orig = hc.update_stats
			hc.update_stats = function(self, unit, ent, arg, ...)
				local ok, err = call(on_player_killfeed, unit, ent, arg)
				if not ok then hook_error("kf", err) end
				return orig(self, unit, ent, arg, ...)
			end
		end
		if B.hooked.kf then bits = bits + 128 end

		t[15] = bits
	end

	local function norm_rot_of(u, node)
		local ok, q = call(Unit.world_rotation, u, node or 0)
		if not ok or not q then return 0 end
		local okr, r = call(math.normalized_angle_from_quaternion, q)
		return okr and num(r, 0) or 0
	end

	local function slaves(em, name)
		if em.has_entities and not em:has_entities(name) then return EMPTY end
		return (em.get_slave_entities and em:get_slave_entities(name)) or EMPTY
	end

	-- ---------- 每帧状态快照（与 ai_bridge 相同用 has_entities + get_slave_entities，零闭包含分配） ----------
	local function write_players_meta(em)
		refresh_player_names()
		local np = 0
		for u, ent in pairs(slaves(em, "character")) do
			if is_unit_alive(u) and np < MAX_PLAYERS then
				np = np + 1
				local base = PM0 + (np - 1) * PMF
				local id = uid(u)
				local cs = EntityAux.has_component(u, "customization") and EntityAux.state(u, "customization") or EMPTY
				local ch = (ent and ent.state) or EMPTY
				local hs = EntityAux.has_component(u, "health") and EntityAux.state(u, "health") or EMPTY
				local seat_u = ch.current_seat_unit
				local veh_id = is_unit_alive(seat_u) and uid(seat_u) or 0
				local seat_i = (veh_id > 0) and num(ch.current_seat_index, 0) or -1

				t[base] = id
				t[base + 1] = sid(B.pnames[id] or "")
				t[base + 2] = num(cs.helmet, 1)
				t[base + 3] = num(cs.body, 1)
				t[base + 4] = num(cs.cape, 1)
				t[base + 5] = num(cs.gender, 1)
				t[base + 6] = num(cs.heavy_armor, 1)
				t[base + 7] = num(cs.all_terrain_boots, 1)
				t[base + 8] = veh_id
				t[base + 9] = seat_i

				-- 追踪倒地/拉起事件进 killfeed
				local is_dn = hs.is_downed == true
				local is_dead = hs.is_dead == true
				local prev = B.prev_dn[id]
				if prev ~= nil then
					if is_dn and not prev and not is_dead then
						push_ev(5, 2, id, -1, 0, sid(B.pnames[id] or ""), -1, -1, 0)
					elseif prev and not is_dn and not is_dead then
						push_ev(5, 3, id, -1, 0, sid(B.pnames[id] or ""), -1, -1, 0)
					end
				end
				B.prev_dn[id] = is_dn
			end
		end
		t[16] = np
	end

	local function write_vehicles(em)
		local nv = 0
		local seen_v = {}
		local function add_vh(u, is_turret)
			if not is_unit_alive(u) or seen_v[u] or nv >= MAX_VEH then return end
			seen_v[u] = true
			local path = unit_path_of(u)
			if not path then return end
			local okp, p = call(Unit.world_position, u, 0)
			if not okp or not p then return end
			local rot = norm_rot_of(u, 0)
			local trot = rot
			local hp = 100
			local flags = 0
			local hs = EntityAux.has_component(u, "health") and EntityAux.state(u, "health")
			if hs then
				hp = num(hs.hitpoints, 100)
				if hs.is_dead then flags = flags + 1 end
			end
			if is_turret then
				local okh, has_nd = call(Unit.has_node, u, "j_rotate_side")
				if okh and has_nd then
					local oknd, nd = call(Unit.node, u, "j_rotate_side")
					if oknd and nd then trot = norm_rot_of(u, nd) end
				end
				flags = flags + 2
			else
				local ss = EntityAux.has_component(u, "seat") and EntityAux.state(u, "seat")
				local wus = ss and ss.seat_weapon_units
				if type(wus) == "table" and is_unit_alive(wus[1]) and wus[1] ~= u then
					trot = norm_rot_of(wus[1], 0)
				end
			end
			nv = nv + 1
			local base = V0 + (nv - 1) * VF
			t[base] = uid(u)
			t[base + 1] = sid(path)
			t[base + 2] = p.x
			t[base + 3] = p.y
			t[base + 4] = p.z
			t[base + 5] = rot
			t[base + 6] = trot
			t[base + 7] = hp
			t[base + 8] = flags
			t[base + 9] = 0
		end
		for u in pairs(slaves(em, "vehicle")) do add_vh(u, false) end
		for u in pairs(slaves(em, "turret")) do add_vh(u, true) end
		for u in pairs(slaves(em, "launcher_turret")) do add_vh(u, true) end
		t[17] = nv
	end

	local function write_projectiles(em)
		local npj = 0
		local seen_p = {}
		local function add_pj(u, pflags)
			if not is_unit_alive(u) or seen_p[u] or npj >= MAX_PROJ then return end
			seen_p[u] = true
			local path = unit_path_of(u)
			if not path then return end
			local okp, p = call(Unit.world_position, u, 0)
			if not okp or not p then return end
			npj = npj + 1
			local base = PJ0 + (npj - 1) * PJF
			t[base] = uid(u)
			t[base + 1] = sid(path)
			t[base + 2] = p.x
			t[base + 3] = p.y
			t[base + 4] = p.z
			t[base + 5] = norm_rot_of(u, 0)
			t[base + 6] = pflags
			t[base + 7] = 0
		end
		-- 1. 抛射物（M-25 迫击炮弹、手雷等，排除战备信标）
		for u, ent in pairs(slaves(em, "throwable")) do
			if is_unit_alive(u) and not EntityAux.has_component(u, "stratagem") then
				local ts = (ent and ent.state) or EMPTY
				local es = EntityAux.has_component(u, "explosive") and EntityAux.state(u, "explosive")
				if (ts.has_been_thrown and not ts.is_static) or (es and es.armed and not es.has_exploded) then
					add_pj(u, 1)
				end
			end
		end
		-- 2. 制导/火箭弹（RPG / EAT / 突击兵 / 机甲导弹）
		for u in pairs(slaves(em, "homing")) do
			add_pj(u, 1)
		end
		-- 3. 持续危害区（毒池 / 火墙 / 烟雾 / 静电力场）
		for u, ent in pairs(slaves(em, "spawn_area_effect")) do
			local s = (ent and ent.state) or EMPTY
			if s.field_active then
				add_pj(u, 3) -- bit0=active | bit1=area_effect
			end
		end
		t[18] = npj
	end

	local function write_props(em)
		local npp = 0
		local function add_pp(id, path_s, x, y, z, rot, timer, kind, active)
			if npp >= MAX_PROPS then return end
			npp = npp + 1
			local base = PP0 + (npp - 1) * PPF
			t[base] = id
			t[base + 1] = sid(path_s or "")
			t[base + 2] = x
			t[base + 3] = y
			t[base + 4] = z
			t[base + 5] = rot
			t[base + 6] = timer
			t[base + 7] = kind
			t[base + 8] = active and 1 or 0
		end
		-- 1. 战备信标（红/蓝光柱）
		for u, ent in pairs(slaves(em, "stratagem")) do
			if is_unit_alive(u) then
				local s = (ent and ent.state) or EMPTY
				local ts = EntityAux.has_component(u, "throwable") and EntityAux.state(u, "throwable")
				if (ts and ts.has_been_thrown) or s.has_been_enabled then
					local p = Unit.world_position(u, 0)
					local info = s.stratagem_info or EMPTY
					local sname = info.name or info.id or ""
					local is_off = (info.flare_type == "danger" or info.category == "offensive" or (info.danger_radius and info.danger_radius > 0))
					add_pp(uid(u), tostring(sname), p.x, p.y, p.z, 0, num(s.activation_time, 0), is_off and 1 or 2, s.has_been_enabled == true)
				end
			end
		end
		-- 2. 空投仓（含真实降落高度 z）
		for u, ent in pairs(slaves(em, "hellpod")) do
			if is_unit_alive(u) then
				local s = (ent and ent.state) or EMPTY
				local p = Unit.world_position(u, 0)
				local dt_rem = num(s.drop_time, 0)
				local z = p.z
				-- 下落阶段若主节点还在地面，用 drop_time 反推真实高空下落轨迹（最后 0.8s 从 32m 垂直砸落）
				if s.drop_state == 1 and dt_rem > 0 and dt_rem <= 1.2 then
					z = p.z + math.min(35.0, dt_rem * 32.0)
				end
				add_pp(uid(u), "gameobjects/gameobject_hellpod", p.x, p.y, z, norm_rot_of(u, 0), dt_rem, 3, s.drop_state == 1)
			end
		end
		-- 3. 撤离信标
		for u, ent in pairs(slaves(em, "extract_beacon")) do
			if is_unit_alive(u) then
				local s = (ent and ent.state) or EMPTY
				local p = Unit.world_position(u, 0)
				add_pp(uid(u), "gameobjects/gameobject_hellpod_extraction_beacon", p.x, p.y, p.z, norm_rot_of(u, 0), num(s.extraction_timer, 0), 4, s.activated == true)
			end
		end
		t[19] = npp
	end

	local function write_camera_6dof()
		local cam = rawget(_G, "CameraManager")
		if not cam then
			t[20] = 0
			return
		end
		local gp = cam.ground_position
		local cp = cam.position
		if type(gp) == "table" and type(cp) == "table" then
			t[20] = 1
			t[21] = num(gp.x, 0)
			t[22] = num(gp.y, 0)
			t[23] = num(cp.x, 0)
			t[24] = num(cp.y, 0)
			t[25] = num(cp.z, 15)
			t[26] = math.deg(num(cam.follow_spin, -math.rad(45)))
			t[27] = math.deg(num(cam.follow_angle, math.rad(65)))
			t[28] = num(cam.follow_distance, 17)
		else
			t[20] = 0
		end
	end

	local function snapshot(comp, dt)
		local em = comp and comp.entity_manager
		if not em then return end

		B.frame = B.frame + 1
		B.time = B.time + num(dt, 0)
		t[7] = B.frame

		install_hooks()
		call(write_players_meta, em)
		call(write_vehicles, em)
		call(write_projectiles, em)
		call(write_props, em)
		call(write_camera_6dof)

		local ab = rawget(_G, "AIBridge")
		t[8] = num(dt, 0)
		t[9] = B.time
		t[29] = num(ab and ab.frame, -1)
		t[6] = B.frame
	end

	local orig_update = CharacterStateMachine.update
	function CharacterStateMachine.update(arg_2_0, arg_2_1, arg_2_2, arg_2_3)
		if B.errors < MAX_ERRORS then
			if seen[arg_2_0] then
				for k in pairs(seen) do seen[k] = nil end
				local ok, err = call(snapshot, arg_2_3, arg_2_2)
				if not ok then
					B.errors = B.errors + 1
					t[11] = B.errors
					write_err(err)
					if B.errors <= 5 then
						local hlog = rawget(_G, "HellBoxLog")
						if type(hlog) == "function" then call(hlog, "ERROR", "replay_rec", "snapshot: " .. tostring(err)) end
					end
				end
			end
			seen[arg_2_0] = true
		end
		return orig_update(arg_2_0, arg_2_1, arg_2_2, arg_2_3)
	end
end
