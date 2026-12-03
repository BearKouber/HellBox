-- [replay puppet v4] 方案 A 原游戏引擎 3D 木偶回放驱动 + 原版风格 HUD + 死因播报（2026-11-27，replay 分支）。
-- 平时完全休眠（无回放帧时不干预正常游戏与联机）。
--
-- V4 方案 A 核心升级（在 V3 全部 P0/P1 安全加固之上）：
-- 1. 动画直通（ek=3）：直接对怪物/潜兵木偶播录像中真实捕获的动画事件（挥刀/扑咬/开枪/换弹/Q 肘击/翻滚/受击/打字）
-- 2. 3D 抛射物（G.projectiles）与场景道具（G.props）：M-25 迫击炮弹 3D 抛物线飞行+尾烟、手雷/导弹、毒池/火墙、战备红蓝光柱+倒计时、空投仓高空砸落、撤离信标
-- 3. 真实爆炸特效 & 持续粒子 & 3D 音效：通过 STR_RING0 传递真实 effect/audio 路径，带白名单前缀与 pcall 保护
-- 4. 载具独立炮塔（APC/HAV/坦克炮塔子单位 + 自动炮台 j_rotate_side）同步 trot；潜兵按录像 appearances 6 件套查原版 CustomizationSettings 穿真实盔甲/头盔/披风/重甲/靴子
-- 5. 完整原版风格 HUD：底部 4 人卡片（真实昵称 + 血/盾 + 武器弹药 + 4 格战备状态/CD）+ 屏幕右上角实时击杀/死亡播报条（Killfeed）
-- 6. 精确 6DoF 镜头：优先使用新录像录下的 CameraManager.position + follow_spin/angle/distance，老录像自动回退公式
do
	local G = ReplayPuppetMod or {}
	ReplayPuppetMod = G

	local VERSION = 4
	local DATA0 = 32
	local EVRING0 = 1600
	local EVRING_CAP = 64
	local EVRING_STRIDE = 10
	local STR_RING0 = 2300
	local STR_CAP = 32
	local STR_SL = 64
	local META0 = 4400
	local META_MAX = 2048
	local OUT0 = 6500
	local OUT_MAX = 256
	local TOTAL_SLOTS = OUT0 + OUT_MAX + 32

	if not G.mb or G.mb[5] ~= VERSION then
		local t = {}
		for i = 1, TOTAL_SLOTS do t[i] = 0 end
		t[1] = tonumber("41827364.5")
		t[2] = tonumber("-314159.25")
		t[3] = tonumber("2718.125")
		t[4] = tonumber("4294967296.625")
		t[5] = VERSION
		G.mb = t
		G.seq = 0
		G.ev_seq = 0
		G.meta_seq = 0
		G.out_seq = 0
	end

	G.active = G.active or false
	G.cam_mode = G.cam_mode or "replay"
	G.players = G.players or {}
	G.enemies = G.enemies or {}
	G.vehicles = G.vehicles or {}
	G.projectiles = G.projectiles or {}
	G.props = G.props or {}
	G.dead_keep = G.dead_keep or {}
	G.enemy_bad = G.enemy_bad or {}
	G.proj_bad = G.proj_bad or {}
	G.prop_bad = G.prop_bad or {}
	G.puppet_units = G.puppet_units or {}
	G.saved_real = G.saved_real or {}
	G.saved_spawners = G.saved_spawners or nil
	G.names = G.names or {}
	G.appearances = G.appearances or {} -- uid -> { helmet, body, cape, gender, heavy_armor, all_terrain_boots }
	G.strats = G.strats or {}           -- uid -> { { name, cd, uses }, ... }
	G.killfeed = G.killfeed or {}       -- { { text, col, ttl }, ... }
	G.hud_meta = G.hud_meta or { gt = 0, obj_d = 0, obj_t = 0, ext = 0, rate = 1.0, paused = false, raycast_z = false }
	G.cam_target = G.cam_target or nil
	G.cam_saved = G.cam_saved or nil
	G.hud_was_hidden = G.hud_was_hidden
	G.screen_gui = G.screen_gui or nil
	G.screen_gui_world = G.screen_gui_world or nil
	G.gui_has_chat = G.gui_has_chat
	G.status_t = G.status_t or 0
	G.sweep_t = G.sweep_t or 0
	G.last_frame_gt = G.last_frame_gt or 0
	G.since_rx = G.since_rx or 0
	G.log_t = G.log_t or 0
	G.snap = G.snap or {}

	-- 40 种敌人共享 ID 表（全部 100% 匹配 lua__generated__unit_paths.lua）
	local ENEMY_BY_ID = {
		{ "bug_hls", "characters/bug_hls/bug_hls", "bugs" },
		{ "bug_impaler", "characters/bug_impaler/bug_impaler", "bugs" },
		{ "bug_scout", "characters/bug_scout/bug_scout", "bugs" },
		{ "bug_scout_jumping", "characters/bug_scout_jumping/bug_scout_jumping", "bugs" },
		{ "bug_stalker", "characters/bug_stalker/bug_stalker", "bugs" },
		{ "bug_tank", "characters/bug_tank/bug_tank", "bugs" },
		{ "bug_tank_heavy", "characters/bug_tank/bug_tank_heavy", "bugs" },
		{ "bug_warrior", "characters/bug_warrior/bug_warrior", "bugs" },
		{ "bug_warrior_commander", "characters/bug_warrior/bug_warrior_commander", "bugs" },
		{ "bug_warrior_elite", "characters/bug_warrior/bug_warrior_elite", "bugs" },
		{ "bug_boss", "characters/bug_boss/bug_boss", "bugs" },
		{ "cyborg_berserker", "characters/cyborg_berserker/cyborg_berserker", "cyborgs" },
		{ "cyborg_berserker_elite", "characters/cyborg_berserker/cyborg_berserker_elite", "cyborgs" },
		{ "cyborg_dog", "characters/cyborg_dog/cyborg_dog_01", "cyborgs" },
		{ "cyborg_dog_01", "characters/cyborg_dog/cyborg_dog_01", "cyborgs" },
		{ "cyborg_hulk", "characters/cyborg_hulk/cyborg_hulk", "cyborgs" },
		{ "cyborg_hulk_assassinate", "characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate", "cyborgs" },
		{ "cyborg_ifv", "characters/cyborg_ifv/cyborg_ifv", "cyborgs" },
		{ "cyborg_initiate", "characters/cyborg_initiate/cyborg_initiate", "cyborgs" },
		{ "cyborg_initiate_elite", "characters/cyborg_initiate/cyborg_initiate_elite", "cyborgs" },
		{ "cyborg_soldier", "characters/cyborg_soldier/cyborg_soldier", "cyborgs" },
		{ "cyborg_soldier_squadleader", "characters/cyborg_soldier/cyborg_soldier_squadleader", "cyborgs" },
		{ "cyborg_soldier_cannon", "characters/cyborg_soldier_cannon/cyborg_soldier_cannon", "cyborgs" },
		{ "cyborg_soldier_grenadelauncher", "characters/cyborg_soldier_grenadelauncher/cyborg_soldier_grenadelauncher", "cyborgs" },
		{ "cyborg_soldier_machinegun", "characters/cyborg_soldier_machinegun/cyborg_soldier_machinegun", "cyborgs" },
		{ "cyborg_soldier_shield", "characters/cyborg_soldier_shield/cyborg_soldier_shield", "cyborgs" },
		{ "cyborg_boss", "characters/cyborg_boss/cyborg_boss", "cyborgs" },
		{ "illuminate_apprentice", "characters/illuminate_apprentice/illuminate_apprentice", "illuminates" },
		{ "illuminate_hunter", "characters/illuminate_hunter/illuminate_hunter", "illuminates" },
		{ "illuminate_hunter_elite", "characters/illuminate_hunter/illuminate_hunter_elite", "illuminates" },
		{ "illuminate_illusionist", "characters/illuminate_illusionist/illuminate_illusionist", "illuminates" },
		{ "illuminate_illusionist_assassinate", "characters/illuminate_illusionist_assassinate/illuminate_illusionist_assassinate", "illuminates" },
		{ "illuminate_obelisk", "characters/illuminate_obelisk/illuminate_obelisk", "illuminates" },
		{ "illuminate_observer", "characters/illuminate_observer/illuminate_observer", "illuminates" },
		{ "illuminate_observer_elite", "characters/illuminate_observer/illuminate_observer_elite", "illuminates" },
		{ "illuminate_observer_obsidian", "characters/illuminate_observer/illuminate_observer_obsidian", "illuminates" },
		{ "illuminate_trickster", "characters/illuminate_trickster/illuminate_trickster", "illuminates" },
		{ "illuminate_tripod", "characters/illuminate_tripod/illuminate_tripod", "illuminates" },
		{ "illuminate_tripod_elite", "characters/illuminate_tripod/illuminate_tripod_elite", "illuminates" },
		{ "illuminate_boss", "characters/illuminate_boss/illuminate_boss", "illuminates" },
	}

	-- 39 种真实游戏内武器（全部 100% 匹配 lua__generated__unit_paths.lua）
	local WEAPON_BY_ID = {
		{ "equipment/wep_assaultrifle_01", "wep_assault_rifle", "AR-19 Liberator" },
		{ "equipment/wep_assaultrifle_02", "wep_assault_rifle", "AR-20L Justice" },
		{ "equipment/wep_assaultrifle_03", "wep_assault_rifle", "AR-22C Patriot" },
		{ "equipment/wep_shotgun_01", "wep_assault_rifle", "SG-225 Breaker" },
		{ "equipment/wep_shotgun_02", "wep_assault_rifle", "SG-8 Punisher" },
		{ "equipment/wep_shotgun_03", "wep_assault_rifle", "DBS-2 Freedom" },
		{ "equipment/wep_laserrifle_01", "wep_assault_rifle", "LAS-5 Scythe" },
		{ "equipment/wep_laserrifle_02", "wep_assault_rifle", "LAS-16 Sickle" },
		{ "equipment/wep_lasershotgun_01", "wep_assault_rifle", "LAS-13 Trident" },
		{ "equipment/wep_lasersmg_01", "wep_assault_rifle", "LAS-12 Tanto" },
		{ "equipment/wep_submachinegun_01", "wep_assault_rifle", "SMG-45 Defender" },
		{ "equipment/wep_submachinegun_02", "wep_assault_rifle", "MP-98 Knight" },
		{ "equipment/wep_submachinegun_03", "wep_assault_rifle", "SMG-34 Ninja" },
		{ "equipment/wep_marksmanrifle_01", "wep_assault_rifle", "LHO-63 Camper" },
		{ "equipment/wep_canisterrifle_01", "wep_assault_rifle", "CR-9 Suppressor" },
		{ "equipment/wep_railgun_01", "wep_assault_rifle", "RX-1 Railgun" },
		{ "equipment/wep_plasma_01", "wep_assault_rifle", "PLAS-1 Scorcher" },
		{ "equipment/wep_arcrifle_01", "wep_assault_rifle", "AC-3 Arc Thrower" },
		{ "equipment/wep_arcshotgun_01", "wep_assault_rifle", "AC-5 Arc Shotgun" },
		{ "equipment/wep_bolt_action_01", "wep_assault_rifle", "M2016 Constitution" },
		{ "equipment/wep_nailgun_01", "wep_assault_rifle", "M-99 Paragon" },
		{ "equipment/wep_pistol_01", "wep_pistol", "P-2 Peacemaker" },
		{ "equipment/wep_revolver_01", "wep_pistol", "P-6 Gunslinger" },
		{ "equipment/wep_flamepistol_01", "wep_pistol", "FLAM-24 Pyro" },
		{ "equipment/wep_plasmapistol_01", "wep_pistol", "PLAS-3 Singe" },
		{ "equipment/wep_mortar_01", "wep_mortar", "M-25 Rumbler" },
		{ "equipment/wep_mg_01", "wep_machinegun", "MG-94 Machinegun" },
		{ "equipment/wep_mg_02", "wep_machinegun", "MGX-42 Machinegun" },
		{ "equipment/wep_machinegun_light", "wep_machinegun", "MG-105 Stalwart" },
		{ "equipment/wep_rpg_01", "wep_assault_rifle", "RL-112 Recoilless" },
		{ "equipment/wep_law_01", "wep_assault_rifle", "EAT-17" },
		{ "equipment/wep_missile_launcher_01", "wep_assault_rifle", "MLS-4X Commando" },
		{ "equipment/wep_grenadelauncher_01", "wep_assault_rifle", "OBL-1 Obliterator" },
		{ "equipment/wep_flamethrower_01", "wep_assault_rifle", "FLAM-40 Incinerator" },
		{ "equipment/wep_chemthrower_01", "wep_assault_rifle", "TOX-13 Avenger" },
		{ "equipment/wep_lasercannon_01", "wep_assault_rifle", "LAS-98 Laser Cannon" },
		{ "equipment/wep_20mm_cannon", "wep_assault_rifle", "AC-22 Dum-Dum" },
		{ "equipment/wep_repairtool_01", "wep_assault_rifle", "REP-80" },
		{ "equipment/wep_saber_01", "wep_pistol", "Saber" },
	}

	-- 12 种载具与炮台（全部 100% 匹配 lua__generated__unit_paths.lua）
	local VEHICLE_BY_ID = {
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
	}

	-- 载具独立炮塔子单位映射（键为 VEHICLE_BY_ID 下标，全部 100% 匹配 lua__generated__unit_paths.lua）
	local VEHICLE_TURRET_BY_ID = {
		[4] = { "gameobjects/gameobject_infantryvehicle_main_turret", 2.0 },
		[5] = { "gameobjects/gameobject_infantryvehicle_cannon_turret", 2.0 },
		[6] = { "gameobjects/gameobject_bike_minigun_turret", 1.1 },
		[7] = { "gameobjects/gameobject_tankdestroyer_turret", 1.85 },
	}

	-- 29 种 3D 抛射物与持续危害区（全部 100% 匹配 lua__generated__unit_paths.lua）
	-- 第三列：nil = 通用，否则需检查阵营包在线
	local PROJECTILE_BY_ID = {
		{ "equipment/equipment_impact_grenade_toxic", nil },
		{ "equipment/equipment_impact_grenade_01", nil },
		{ "equipment/equipment_impact_grenade_02", nil },
		{ "equipment/equipment_impact_grenade_03", nil },
		{ "equipment/equipment_impact_grenade_incendiary", nil },
		{ "equipment/equipment_grenade_01", nil },
		{ "equipment/equipment_grenade_incendiary", nil },
		{ "equipment/equipment_grenade_smoke", nil },
		{ "equipment/equipment_grenade_stun", nil },
		{ "equipment/equipment_satchelcharge_01", nil },
		{ "equipment/equipment_satchelcharge_02", nil },
		{ "gameobjects/gameobject_homing_missile_01", nil },
		{ "gameobjects/gameobject_homing_missile_02", nil },
		{ "gameobjects/gameobject_homing_missile_anti_tank", nil },
		{ "gameobjects/gameobject_homing_missile_mech", nil },
		{ "gameobjects/gameobject_airsupport_missile", nil },
		{ "characters/cyborg_soldier/cyborg_soldier_grenade", "cyborgs" },
		{ "characters/cyborg_boss/cyborg_boss_grenade", "cyborgs" },
		{ "characters/bug_boss/poison_booger", "bugs" },
		{ "characters/illuminate_apprentice/illuminate_apprentice_bomb", "illuminates" },
		{ "characters/illuminate_illusionist/illuminate_illusionist_bomb", "illuminates" },
		{ "characters/illuminate_illusionist/illuminate_councilmember_bomb", "illuminates" },
		{ "gameobjects/gameobject_toxic_area", nil },
		{ "gameobjects/gameobject_napalm_area", nil },
		{ "gameobjects/gameobject_flamethrower_napalm_area", nil },
		{ "gameobjects/gameobject_flamepistol_napalm_area", nil },
		{ "gameobjects/gameobject_static_field", nil },
		{ "gameobjects/gameobject_smoke_area", nil },
		{ "gameobjects/gameobject_lava_area", nil },
	}

	-- 8 种场景道具（全部 100% 匹配 lua__generated__unit_paths.lua）
	local PROP_BY_ID = {
		"gameobjects/flare_01",
		"gameobjects/gameobject_hellpod",
		"gameobjects/gameobject_hellpod_extraction_beacon",
		"gameobjects/gameobject_hellpod_hellbomb",
		"gameobjects/gameobject_hellpod_distractor_01",
		"gameobjects/gameobject_hellpod_emergency_beacon_01",
		"gameobjects/gameobject_oildrill_beacon",
		"gameobjects/shuttle_crashed_escort",
	}

	-- 全部 26 种原版 TracerSettings（与 lua__settings__tracer_settings.lua 100% 对齐）
	local TRACER_BY_ID = {
		"rifle_tracer",
		"rifle_bullet",
		"rifle_bullet_ap",
		"pistol_bullet",
		"pistol_bullet_ap",
		"pistol_bullet_stun",
		"pistol_bullet_stun_ap",
		"nailgun_bullet",
		"minigun_tracer",
		"strafingrun_tracer",
		"shotgun_shrapnel",
		"shotgun_shrapnel_flachette",
		"shotgun_shrapnel_burn",
		"railgun_trail",
		"railgun_unstop_trail",
		"railgun_unstop_stun_trail",
		"rpg_trail",
		"rpg_trail_ap",
		"apc_mg_trail",
		"canister_trail",
		"canister_trail_ap",
		"plasma_trail",
		"cyborg_tracer",
		"cyborg_tracer_long",
		"cyborg_cannon_tracer",
		"illuminate_hunter",
	}

	local SLOT_COLORS = {
		{ 250, 204, 21 },  -- P1 金黄
		{ 56, 189, 248 },  -- P2 天蓝
		{ 74, 222, 128 },  -- P3 翠绿
		{ 244, 114, 182 }, -- P4 玫粉
	}

	local KF_COLORS = {
		[1] = { 248, 113, 113 }, -- 敌人击杀红
		[2] = { 244, 114, 182 }, -- 队友友伤玫红
		[3] = { 251, 146, 60 },  -- 空投/载具/倒地橙
		[4] = { 74, 222, 128 },  -- 拉起绿
		[5] = { 186, 204, 224 }, -- 其他灰蓝
	}

	local SOUND_PREFIXES = {
		"wep_", "exp_", "strat_", "veh_", "hellpod", "alarm",
		"enemy_", "bug_", "cyborg_", "illuminate_", "drop_", "shuttle", "extract",
	}

	local function sound_safe(name)
		if type(name) ~= "string" or #name < 4 or #name > 60 then return false end
		for i = 1, #SOUND_PREFIXES do
			local p = SOUND_PREFIXES[i]
			if string.sub(name, 1, #p) == p then return true end
		end
		return false
	end

	local function effect_safe(name)
		return type(name) == "string" and #name > 8 and #name <= 63 and string.sub(name, 1, 8) == "effects/"
	end

	local function log_err(msg)
		if G.log_t <= 0 and rawget(_G, "HellBoxLog") then
			G.log_t = 2.0
			pcall(HellBoxLog, "replay_puppet", tostring(msg))
		end
	end

	local function game_ctx()
		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		if not sm or sm:get_current_state_name() ~= "game" then return nil end
		local st = sm:get_current_state()
		if type(st) ~= "table" or not st.world_proxy then return nil end
		local ok, world = pcall(function() return st.world_proxy:get_world() end)
		if not ok or not world then return nil end
		return st, world
	end

	local function is_multiplayer()
		local ng = rawget(_G, "NetworkGlobal")
		if not ng or not ng.lobby or not ng.lobby.members then return false end
		local ok, m = pcall(ng.lobby.members, ng.lobby)
		return ok and type(m) == "table" and #m > 1
	end

	local function race_online(race)
		if not race then return true end
		local pm = rawget(_G, "Boot") and Boot.package_manager
		if not pm or not pm.is_package_online then return false end
		local ok, on = pcall(pm.is_package_online, pm, "resource_packages/race_" .. race)
		return ok and on == true
	end

	local function destroy_actors(u)
		local ok, n = pcall(Unit.num_actors, u)
		if not ok or type(n) ~= "number" or n <= 0 then return end
		for i = 1, n do
			pcall(Unit.destroy_actor, u, i - 1)
		end
	end

	local function safe_destroy(world, u)
		if u then
			G.puppet_units[u] = nil
			if Unit.alive(u) then pcall(World.destroy_unit, world, u) end
		end
	end

	local function has_anim(u, ev_name)
		local okh, has = pcall(Unit.has_animation_event, u, ev_name)
		return okh and has == true
	end

	local function try_anim(u, ev_name)
		if type(ev_name) ~= "string" or ev_name == "" or not has_anim(u, ev_name) then return false end
		return pcall(Unit.animation_event, u, ev_name)
	end

	local function find_var(u, name)
		local ok, idx = pcall(Unit.animation_find_variable, u, name)
		return (ok and idx) or nil
	end

	local function set_var(u, idx, val)
		if idx then pcall(Unit.animation_set_variable, u, idx, val) end
	end

	local function rot_norm_to_quat(rot_norm)
		local r = (rot_norm or 0) % 1.0
		return math.normalized_angle_to_quaternion(r)
	end

	local function shortest_norm_delta(a, b)
		local d = (b % 1.0) - (a % 1.0)
		if d > 0.5 then d = d - 1.0
		elseif d < -0.5 then d = d + 1.0 end
		return d
	end

	local function angle_z_deg(v1, v2)
		local ok, rad = pcall(Vector3.angle_z, v1, v2)
		return (ok and type(rad) == "number") and math.deg(rad) or 0
	end

	local function sample_ground_z(world, x, y, fallback_z)
		local okp, pw = pcall(World.physics_world, world)
		if not okp or not pw then return fallback_z end
		local ok, hit, hit_pos = pcall(
			PhysicsWorld.immediate_raycast, pw,
			Vector3(x, y, 50.0), Vector3.down(), 100.0,
			"closest", "collision_filter", "enemy_ground_check"
		)
		if ok and hit and hit_pos then return hit_pos.z end
		return fallback_z
	end

	local function read_str_slot(slot_1based)
		local idx = math.floor(slot_1based or 0)
		if idx < 1 or idx > STR_CAP then return nil end
		local t = G.mb
		local base = STR_RING0 + (idx - 1) * STR_SL
		local n = math.floor(t[base] or 0)
		if n <= 0 or n >= STR_SL then return nil end
		local bs = {}
		for i = 1, n do
			local b = math.floor(t[base + i] or 0)
			if b < 0 or b > 255 then return nil end
			bs[i] = string.char(b)
		end
		return table.concat(bs)
	end

	local function write_status(st)
		local t = G.mb
		local race = st and st.generated_level and st.generated_level.enemy or "none"
		local seed = st and st.generated_level and st.generated_level.seed or -1
		local mp = is_multiplayer() and 1 or 0
		local np, ne, nv, npj, npp = 0, 0, 0, 0, 0
		for _ in pairs(G.players) do np = np + 1 end
		for _ in pairs(G.enemies) do ne = ne + 1 end
		for _ in pairs(G.vehicles) do nv = nv + 1 end
		for _ in pairs(G.projectiles) do npj = npj + 1 end
		for _ in pairs(G.props) do npp = npp + 1 end
		local s = string.format("game=%d;active=%d;race=%s;seed=%s;mp=%d;p=%d;e=%d;v=%d;pj=%d;pp=%d;cam=%s",
			st and 1 or 0, G.active and 1 or 0, tostring(race), tostring(seed), mp, np, ne, nv, npj, npp, tostring(G.cam_mode))
		local n = math.min(#s, OUT_MAX)
		for i = 1, n do t[OUT0 + 1 + i] = string.byte(s, i) end
		t[OUT0 + 1] = n
		G.out_seq = G.out_seq + 1
		t[OUT0] = G.out_seq
	end

	-- ---------------------------------------------------------------- 玩家外观 6 件套应用
	local function build_appearance_parts(uid)
		local app = G.appearances[uid]
		local cs = rawget(_G, "CustomizationSettings")
		if app and type(cs) == "table" then
			local parts = {}
			local function add_part(cat, idx)
				local tbl = cs[cat]
				local rec = tbl and tbl[idx]
				if rec and type(rec.unit_path) == "string" and rec.unit_path ~= "" then
					parts[#parts + 1] = rec.unit_path
				end
			end
			-- body + gender
			local g_tbl = cs.gender and cs.gender[app[4] or 1]
			local g_name = (g_tbl and g_tbl.name) or "male"
			local b_tbl = cs.body and cs.body[app[2] or 1]
			local b_rec = b_tbl and (b_tbl[g_name] or b_tbl.male)
			if b_rec and type(b_rec.unit_path) == "string" then
				parts[#parts + 1] = b_rec.unit_path
			end
			add_part("helmet", app[1] or 1)
			add_part("cape", app[3] or 1)
			add_part("heavy_armor", app[5] or 1)
			add_part("all_terrain_boots", app[6] or 1)
			if #parts >= 2 then return parts end
		end
		local cape_idx = (uid % 5) + 1
		return {
			"characters/helldiver_private_01/helldiver_default_male_01",
			"characters/helldiver_private_01/helldiver_default_helmet_01",
			"characters/helldiver_private_01/helldiver_default_cape_0" .. tostring(cape_idx),
		}
	end

	local function reskin_player(world, p)
		if not p or not Unit.alive(p.unit) then return end
		for _, sub in ipairs(p.subs or {}) do safe_destroy(world, sub) end
		local pos = Unit.world_position(p.unit, 0)
		local rot = Unit.world_rotation(p.unit, 0)
		local subs = {}
		for _, path in ipairs(build_appearance_parts(p.uid)) do
			local okp, pu = pcall(World.spawn_unit, world, path, pos, rot)
			if okp and pu then
				G.puppet_units[pu] = true
				pcall(UnitAux.skin_item, p.unit, pu, world, false)
				if p.hidden then pcall(Unit.set_unit_visibility, pu, false) end
				subs[#subs + 1] = pu
			end
		end
		p.subs = subs
		p.app_ver = G.meta_seq
	end

	local function poll_meta(world)
		local t = G.mb
		local seq = t[META0]
		if seq == G.meta_seq or seq <= 0 then return end
		G.meta_seq = seq
		local len = math.floor(t[META0 + 1] or 0)
		if len <= 0 or len > META_MAX - 2 then return end
		local bytes = {}
		for i = 1, len do
			local b = math.floor(t[META0 + 1 + i] or 0)
			if b < 0 or b > 255 then return end
			bytes[i] = string.char(b)
		end
		local raw = table.concat(bytes)
		local app_changed = false
		for line in string.gmatch(raw, "[^\r\n]+") do
			local prefix, rest = string.match(line, "^([NAS]):(.+)$")
			if prefix == "N" then
				local k, v = string.match(rest, "^(%d+)=(.+)$")
				if k and v then G.names[tonumber(k)] = v end
			elseif prefix == "A" then
				local k, v = string.match(rest, "^(%d+)=(.+)$")
				if k and v then
					local arr = {}
					for num_s in string.gmatch(v, "%d+") do arr[#arr + 1] = tonumber(num_s) end
					if #arr >= 4 then
						G.appearances[tonumber(k)] = arr
						app_changed = true
					end
				end
			elseif prefix == "S" then
				local k, v = string.match(rest, "^(%d+)=(.*)$")
				if k then
					local slots = {}
					for item in string.gmatch(v, "[^;]+") do
						local sn, cd_s, us_s = string.match(item, "^([^|]*)|([^|]*)|([^|]*)$")
						if sn and sn ~= "" then
							slots[#slots + 1] = { sn, tonumber(cd_s) or 0, tonumber(us_s) or -1 }
						end
					end
					G.strats[tonumber(k)] = slots
				end
			end
		end
		if app_changed and world then
			for _, p in pairs(G.players) do
				if G.appearances[p.uid] and p.app_ver ~= G.meta_seq then
					reskin_player(world, p)
				end
			end
		end
	end

	local function destroy_screen_gui()
		if G.screen_gui and G.screen_gui_world then
			pcall(World.destroy_gui, G.screen_gui_world, G.screen_gui)
		end
		G.screen_gui = nil
		G.screen_gui_world = nil
		G.gui_has_chat = nil
	end

	local function ensure_screen_gui(world)
		if G.screen_gui and G.screen_gui_world == world then return G.screen_gui end
		destroy_screen_gui()
		local ok, gui = pcall(World.create_screen_gui, world, "immediate", "material", "fonts/fonts")
		if ok and gui then
			G.screen_gui = gui
			G.screen_gui_world = world
			local okm, mat = pcall(Gui.material, gui, "chat")
			G.gui_has_chat = (okm and mat ~= nil)
			return gui
		end
		return nil
	end

	local function sweep_real_enemies(st)
		local em = st and st.entity_manager
		local sp = st and st.entity_spawner
		if not em or not em.all_slaves_iterator or not sp or not sp.despawn_entity then return end
		local to_kill = {}
		pcall(function()
			for eu in em:all_slaves_iterator("enemy") do
				if eu and Unit.alive(eu) and not G.puppet_units[eu] then
					to_kill[#to_kill + 1] = eu
				end
			end
		end)
		for i = 1, #to_kill do
			pcall(sp.despawn_entity, sp, to_kill[i])
		end
	end

	local function hide_real_world(st)
		if st.hud and st.hud.hidden ~= nil then
			if G.hud_was_hidden == nil then G.hud_was_hidden = st.hud.hidden end
			st.hud.hidden = true
		end
		if not G.saved_spawners then
			G.saved_spawners = {
				enc = st.encounter_manager and st.encounter_manager.disabled,
				pat = st.patrol_manager and st.patrol_manager.disabled,
			}
		end
		if st.encounter_manager and st.encounter_manager.set_disabled then
			pcall(st.encounter_manager.set_disabled, st.encounter_manager, true)
		end
		if st.patrol_manager and st.patrol_manager.set_disabled then
			pcall(st.patrol_manager.set_disabled, st.patrol_manager, true)
		end
		local em = st.entity_manager
		if em and em.all_slaves_iterator then
			local chars = {}
			pcall(function()
				for u in em:all_slaves_iterator("character") do
					if u and Unit.alive(u) and not G.puppet_units[u] then chars[#chars + 1] = u end
				end
			end)
			for i = 1, #chars do
				local u = chars[i]
				local hs = EntityAux.state(u, "health")
				local cs = EntityAux.state(u, "customization")
				local is = EntityAux.state(u, "inventory")
				if not G.saved_real[u] then
					G.saved_real[u] = {
						inv = hs and hs.invincible,
						vis = cs and cs.visible,
						inv_hid = is and is.inventory_hidden,
					}
				end
				if hs then hs.invincible = true end
				if cs then cs.visible = false end
				if is then is.inventory_hidden = true end
			end
		end
		sweep_real_enemies(st)
	end

	local function restore_real_world(st)
		if st and st.hud and G.hud_was_hidden ~= nil then
			st.hud.hidden = G.hud_was_hidden
			G.hud_was_hidden = nil
		end
		if st and G.saved_spawners then
			if st.encounter_manager and st.encounter_manager.set_disabled then
				pcall(st.encounter_manager.set_disabled, st.encounter_manager, G.saved_spawners.enc == true)
			end
			if st.patrol_manager and st.patrol_manager.set_disabled then
				pcall(st.patrol_manager.set_disabled, st.patrol_manager, G.saved_spawners.pat == true)
			end
			G.saved_spawners = nil
		end
		for u, rec in pairs(G.saved_real) do
			if Unit.alive(u) then
				local hs = EntityAux.state(u, "health")
				local cs = EntityAux.state(u, "customization")
				local is = EntityAux.state(u, "inventory")
				if hs and rec.inv ~= nil then hs.invincible = rec.inv end
				if cs and rec.vis ~= nil then cs.visible = rec.vis end
				if is and rec.inv_hid ~= nil then is.inventory_hidden = rec.inv_hid end
			end
		end
		G.saved_real = {}
		local cam = rawget(_G, "CameraManager")
		if cam and G.cam_saved then
			cam.ignore_level_bounds = false
			if G.cam_saved.follow_spin ~= nil then cam.follow_spin = G.cam_saved.follow_spin end
			if G.cam_saved.follow_angle ~= nil then cam.follow_angle = G.cam_saved.follow_angle end
			if G.cam_saved.follow_distance ~= nil then cam.follow_distance = G.cam_saved.follow_distance end
			pcall(cam.set_state, cam, G.cam_saved.state or "follow")
			G.cam_saved = nil
		end
		G.cam_target = nil
	end

	local function destroy_all_puppets(world)
		if world then
			for _, p in pairs(G.players) do
				for _, sub in ipairs(p.subs or {}) do safe_destroy(world, sub) end
				safe_destroy(world, p.wp_unit)
				safe_destroy(world, p.unit)
			end
			for _, e in pairs(G.enemies) do safe_destroy(world, e.unit) end
			for _, v in pairs(G.vehicles) do
				safe_destroy(world, v.turret_unit)
				safe_destroy(world, v.unit)
			end
			for _, pr in pairs(G.projectiles) do safe_destroy(world, pr.unit) end
			for _, pp in pairs(G.props) do safe_destroy(world, pp.unit) end
			for _, d in ipairs(G.dead_keep) do safe_destroy(world, d.unit) end
		end
		G.players, G.enemies, G.vehicles = {}, {}, {}
		G.projectiles, G.props, G.dead_keep = {}, {}, {}
		G.enemy_bad, G.proj_bad, G.prop_bad, G.puppet_units = {}, {}, {}, {}
		G.killfeed = {}
	end

	local function set_active(st, world, on)
		if on == G.active then return end
		if on then
			if is_multiplayer() then
				log_err("blocked activation in multiplayer lobby")
				return
			end
			hide_real_world(st)
			ensure_screen_gui(world)
			local cam = rawget(_G, "CameraManager")
			if cam and not G.cam_saved then
				G.cam_saved = {
					state = cam.state,
					follow_distance = cam.follow_distance,
					follow_angle = cam.follow_angle,
					follow_spin = cam.follow_spin,
				}
				pcall(cam.set_state, cam, G.cam_mode == "free" and "free" or "static")
			end
			G.ev_seq = G.mb[EVRING0] or 0
			G.since_rx = 0
			G.active = true
		else
			G.active = false
			destroy_all_puppets(world)
			destroy_screen_gui()
			restore_real_world(st)
		end
	end

	-- ---------------------------------------------------------------- 潜兵木偶
	local function attach_weapon(world, p, wp_id)
		if p.wp_id == wp_id then return end
		p.wp_id = wp_id
		safe_destroy(world, p.wp_unit)
		p.wp_unit = nil
		local spec = WEAPON_BY_ID[wp_id] or WEAPON_BY_ID[1]
		p.wep_anim = spec[2]
		p.wp_label = spec[3]
		local ok, wu = pcall(World.spawn_unit, world, spec[1], Unit.world_position(p.unit, 0), Quaternion.identity())
		if ok and wu then
			G.puppet_units[wu] = true
			destroy_actors(wu)
			p.wp_unit = wu
			pcall(function()
				local lsm = rawget(_G, "LuaSettingsManager")
				local eq = lsm and lsm:get_settings_by_unit(wu)
				local info = eq and eq.equipment_info
				local ni = Unit.node(p.unit, (info and info.wield_node) or "r_hand_attach")
				World.link_unit(world, wu, 0, p.unit, ni)
				if info and info.wield_offset then
					Unit.set_local_position(wu, 0, Vector3(info.wield_offset[1], info.wield_offset[2], info.wield_offset[3]))
				end
				if info and info.wield_rotation then
					Unit.set_local_rotation(wu, 0, Quaternion.from_yaw_pitch_roll(
						math.rad(info.wield_rotation[1]), math.rad(info.wield_rotation[2]), math.rad(info.wield_rotation[3])
					))
				end
			end)
			if p.hidden then pcall(Unit.set_unit_visibility, wu, false) end
		end
		try_anim(p.unit, p.wep_anim)
	end

	local function get_or_spawn_player(world, uid, x, y, z, fx, fy)
		local p = G.players[uid]
		if p then
			if Unit.alive(p.unit) then return p end
			for _, sub in ipairs(p.subs or {}) do safe_destroy(world, sub) end
			safe_destroy(world, p.wp_unit)
			G.players[uid] = nil
		end
		local pos = Vector3(x, y, z)
		local f = Vector3(fx, fy, 0)
		if Vector3.length(f) < 0.01 then f = Vector3(0, 1, 0) else f = Vector3.normalize(f) end
		local rot = Quaternion.look(f, Vector3.up())
		local ok, u = pcall(World.spawn_unit, world, "characters/helldiver_private_01/helldiver_private_01", pos, rot)
		if not ok or not u then return nil end
		G.puppet_units[u] = true
		destroy_actors(u)
		pcall(Unit.set_unit_visibility, u, false)
		try_anim(u, "no_animation_fullbody")
		try_anim(u, "no_animation")
		try_anim(u, "wep_assault_rifle")
		p = {
			uid = uid, unit = u, subs = {}, wp_unit = nil, wp_id = nil,
			wep_anim = "wep_assault_rifle", wp_label = "AR-19",
			spd_idx = find_var(u, "move_speed"), dir_idx = find_var(u, "walk_direction"),
			x = x, y = y, z = z, tx = x, ty = y, tz = z,
			fx = f.x, fy = f.y, tfx = f.x, tfy = f.y,
			vx = 0, vy = 0, speed = 0, age = 0, anim_upper = nil, anim_lower = nil, hidden = false,
			real_anim_hold = 0, app_ver = -1,
			hp = 100, mhp = 100, sh = 0, rnd = 0, mag = 0, slot = 1, flags = 0, veh = 0,
		}
		reskin_player(world, p)
		G.players[uid] = p
		return p
	end

	local function set_player_visible(p, vis)
		if p.hidden == (not vis) then return end
		p.hidden = not vis
		for _, sub in ipairs(p.subs or {}) do
			if Unit.alive(sub) then pcall(Unit.set_unit_visibility, sub, vis) end
		end
		if p.wp_unit and Unit.alive(p.wp_unit) then pcall(Unit.set_unit_visibility, p.wp_unit, vis) end
	end

	local function update_player(world, uid, x, y, z, fx, fy, vx, vy, flags, wp_id, veh_uid, seat, hp, mhp, sh, rnd, mag, slot)
		local p = get_or_spawn_player(world, uid, x, y, z, fx, fy)
		if not p then return end
		local dx, dy = x - p.tx, y - p.ty
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist > 4.0 then p.x, p.y, p.z = x, y, z end
		p.tx, p.ty, p.tz = x, y, z
		local fl = math.sqrt(fx * fx + fy * fy)
		if fl > 0.01 then fx, fy = fx / fl, fy / fl else fx, fy = p.tfx, p.tfy end
		if (fx * p.tfx + fy * p.tfy) < 0.34 then p.fx, p.fy = fx, fy end
		p.tfx, p.tfy = fx, fy
		p.vx, p.vy = vx, vy
		local real_spd = math.sqrt(vx * vx + vy * vy)
		local rate = G.hud_meta.paused and 0.0 or (G.hud_meta.rate or 1.0)
		p.speed = real_spd * rate
		p.hp, p.mhp, p.sh, p.rnd, p.mag, p.slot, p.flags, p.veh = hp, mhp, sh, rnd, mag, slot, flags, veh_uid
		p.seen = true

		attach_weapon(world, p, wp_id)
		local in_veh = veh_uid and veh_uid > 0
		set_player_visible(p, not in_veh)
		if in_veh or p.age < 0.08 then return end

		local is_dn = math.floor(flags / 2) % 2 == 1
		local is_dead = math.floor(flags / 4) % 2 == 1
		local is_dg = math.floor(flags / 8) % 2 == 1
		local is_fire = math.floor(flags / 16) % 2 == 1
		local is_aim = math.floor(flags / 32) % 2 == 1
		local is_melee = math.floor(flags / 128) % 2 == 1

		-- 若刚刚收到原生 anim 直通事件（如换弹/肘击/输战备），短暂保持上身动作不被覆盖
		local want_upper, want_lower
		if is_dead then
			want_upper, want_lower = "ragdoll_die", "ragdoll_die"
		elseif is_dn then
			want_upper = is_aim and "downed_aim" or "downed_idle"
			want_lower = (not G.hud_meta.paused and real_spd > 0.35) and "crawl" or want_upper
		elseif is_dg then
			want_upper, want_lower = "roll_forward", "roll_forward"
		else
			want_upper = (is_melee and has_anim(p.unit, "melee") and "melee")
				or (is_aim and "aim") or (is_fire and "aim_hip") or "idle_upper"
			if G.hud_meta.paused or real_spd < 0.25 then
				want_lower = "idle_lower"
			elseif is_aim or real_spd < 2.2 then
				want_lower = "walk"
			elseif real_spd < 5.0 or not has_anim(p.unit, "run") then
				want_lower = "jog"
			else
				want_lower = "run"
			end
		end

		if (p.real_anim_hold or 0) <= 0 or is_dead then
			if want_upper ~= p.anim_upper then
				p.anim_upper = want_upper
				try_anim(p.unit, p.wep_anim)
				try_anim(p.unit, want_upper)
			end
		end
		if want_lower ~= p.anim_lower then
			p.anim_lower = want_lower
			try_anim(p.unit, want_lower)
		end
		local spd_val = (want_lower == "walk") and math.min(p.speed, 3.0)
			or (want_lower == "jog") and math.min(p.speed, 7.5)
			or (want_lower == "run") and math.min(p.speed, 9.0) or 0.0
		set_var(p.unit, p.spd_idx, spd_val)
		if real_spd > 0.2 then
			set_var(p.unit, p.dir_idx, angle_z_deg(Vector3(fx, fy, 0), Vector3(vx / real_spd, vy / real_spd, 0)))
		else
			set_var(p.unit, p.dir_idx, 0)
		end
	end

	-- ---------------------------------------------------------------- 怪物木偶
	local function kill_enemy_puppet(world, e)
		if not Unit.alive(e.unit) then return end
		if has_anim(e.unit, "death") then
			pcall(Unit.animation_event, e.unit, "death")
			G.dead_keep[#G.dead_keep + 1] = { unit = e.unit, ttl = 1.5, z0 = e.z }
		else
			safe_destroy(world, e.unit)
		end
	end

	local function update_enemy(world, eid, et_id, x, y, z, rot_norm, hp, speed_ms, flags, seek_jump)
		local is_dead = flags % 2 == 1
		local is_atk = math.floor(flags / 4) % 2 == 1
		local e = G.enemies[eid]
		if not e then
			if is_dead or G.enemy_bad[eid] then return end
			local spec = ENEMY_BY_ID[et_id]
			if not spec or not race_online(spec[3]) then return end
			local gz = G.hud_meta.raycast_z and sample_ground_z(world, x, y, z) or z
			local ok, u = pcall(World.spawn_unit, world, spec[2], Vector3(x, y, gz), rot_norm_to_quat(rot_norm))
			if not ok or not u then
				G.enemy_bad[eid] = true
				log_err("spawn enemy failed: " .. tostring(spec[2]))
				return
			end
			G.puppet_units[u] = true
			destroy_actors(u)
			local move_ev = (has_anim(u, "jog") and "jog")
				or (has_anim(u, "walk") and "walk")
				or (has_anim(u, "move") and "move") or nil
			local idle_ev = (has_anim(u, "idle") and "idle") or nil
			local atk_ev = (has_anim(u, "attack") and "attack")
				or (has_anim(u, "melee") and "melee")
				or (has_anim(u, "fire") and "fire") or nil
			if idle_ev then pcall(Unit.animation_event, u, idle_ev) end
			e = {
				eid = eid, unit = u,
				x = x, y = y, z = gz, tx = x, ty = y, tz = gz,
				gz = gz, gx = x, gy = y, g_age = 0,
				rot = rot_norm % 1.0, trot = rot_norm % 1.0,
				spd_idx = find_var(u, "move_speed"),
				dir_idx = find_var(u, "walk_direction"),
				move_ev = move_ev, idle_ev = idle_ev, atk_ev = atk_ev,
				anim_state = "idle", was_atk = false, atk_hold = 0, real_anim_hold = 0,
			}
			G.enemies[eid] = e
		end

		if is_dead then
			if seek_jump then safe_destroy(world, e.unit) else kill_enemy_puppet(world, e) end
			G.enemies[eid] = nil
			return
		end

		local tz = z
		if G.hud_meta.raycast_z then
			local gdist = math.sqrt((x - e.gx) * (x - e.gx) + (y - e.gy) * (y - e.gy))
			if e.g_age >= 0.25 or gdist >= 1.0 then
				e.gz = sample_ground_z(world, x, y, e.gz)
				e.gx, e.gy, e.g_age = x, y, 0
			end
			tz = e.gz
		end

		local dx, dy = x - e.tx, y - e.ty
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist > 4.0 then e.x, e.y, e.z = x, y, tz end
		e.tx, e.ty, e.tz = x, y, tz
		e.trot = rot_norm % 1.0
		e.seen = true

		local rate = G.hud_meta.paused and 0.0 or (G.hud_meta.rate or 1.0)
		local scaled_spd = speed_ms * rate

		if G.hud_meta.paused then
			if e.anim_state ~= "idle" and e.idle_ev then
				pcall(Unit.animation_event, e.unit, e.idle_ev)
				e.anim_state = "idle"
			end
		elseif (e.real_anim_hold or 0) > 0 then
			-- 正在播放录像里真实捕获的动作事件，不覆盖
		elseif is_atk and not e.was_atk and e.atk_ev then
			pcall(Unit.animation_event, e.unit, e.atk_ev)
			e.anim_state = "atk"
			e.atk_hold = 0.6
		elseif e.atk_hold <= 0 then
			if speed_ms > 0.15 then
				if e.anim_state ~= "move" and e.move_ev then
					pcall(Unit.animation_event, e.unit, e.move_ev)
					e.anim_state = "move"
				end
			else
				if e.anim_state ~= "idle" and e.idle_ev then
					pcall(Unit.animation_event, e.unit, e.idle_ev)
					e.anim_state = "idle"
				end
			end
		end
		e.was_atk = is_atk

		set_var(e.unit, e.spd_idx, math.min(scaled_spd, 10.0))
		if dist > 0.005 and dist < 4.0 and e.dir_idx then
			local fwd = Quaternion.forward(rot_norm_to_quat(e.trot))
			local fdir = Vector3(fwd.x, fwd.y, 0)
			if Vector3.length(fdir) > 0.01 then
				set_var(e.unit, e.dir_idx, angle_z_deg(Vector3.normalize(fdir), Vector3(dx / dist, dy / dist, 0)))
			end
		else
			set_var(e.unit, e.dir_idx, 0)
		end
	end

	-- ---------------------------------------------------------------- 载具 / 炮台（含独立炮塔同步）
	local function update_vehicle(world, vid, vt_id, x, y, z, rot_norm, trot_norm)
		local v = G.vehicles[vid]
		if not v then
			local path = VEHICLE_BY_ID[vt_id]
			if not path then return end
			local ok, u = pcall(World.spawn_unit, world, path, Vector3(x, y, z), rot_norm_to_quat(rot_norm))
			if not ok or not u then return end
			G.puppet_units[u] = true
			destroy_actors(u)
			try_anim(u, "activate")
			local tu = nil
			local tz_off = 0
			local tspec = VEHICLE_TURRET_BY_ID[vt_id]
			if tspec then
				local okt, twu = pcall(World.spawn_unit, world, tspec[1], Vector3(x, y, z + tspec[2]), rot_norm_to_quat(trot_norm))
				if okt and twu then
					G.puppet_units[twu] = true
					destroy_actors(twu)
					tu = twu
					tz_off = tspec[2]
				end
			end
			local rot_node = nil
			local okh, has_nd = pcall(Unit.has_node, u, "j_rotate_side")
			if okh and has_nd then
				local oknd, rn = pcall(Unit.node, u, "j_rotate_side")
				if oknd and rn then rot_node = rn end
			end
			v = {
				vid = vid, unit = u, turret_unit = tu, turret_z = tz_off,
				rot_node = rot_node,
				x = x, y = y, z = z, tx = x, ty = y, tz = z,
				rot = rot_norm % 1.0, trot = rot_norm % 1.0,
				turret_rot = trot_norm % 1.0, turret_trot = trot_norm % 1.0,
				spd_idx = find_var(u, "move_speed"), dir_idx = find_var(u, "walk_direction"),
				age = 0, jogged = false, speed = 0,
			}
			G.vehicles[vid] = v
		end
		local dx, dy = x - v.tx, y - v.ty
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist > 4.0 then v.x, v.y, v.z = x, y, z end
		v.tx, v.ty, v.tz = x, y, z
		v.trot = rot_norm % 1.0
		v.turret_trot = trot_norm % 1.0
		local rate = G.hud_meta.paused and 0.0 or (G.hud_meta.rate or 1.0)
		v.speed = v.speed * 0.65 + (dist < 4.0 and dist * 60.0 or 0) * 0.35
		v.seen = true
		if v.age >= 1.1 and not v.jogged then
			v.jogged = true
			try_anim(v.unit, "jog")
		end
		set_var(v.unit, v.spd_idx, math.min(v.speed * rate, 6.0))
		set_var(v.unit, v.dir_idx, 0)
	end

	-- ---------------------------------------------------------------- 3D 抛射物 & 危害区（M-25 迫击炮弹 / 手雷 / 毒池 / 火墙）
	local function update_projectile(world, pid, pr_id, x, y, z, rot_norm, pflags)
		local pr = G.projectiles[pid]
		if not pr then
			if G.proj_bad[pid] then return end
			local spec = PROJECTILE_BY_ID[pr_id]
			if not spec or not race_online(spec[2]) then return end
			local ok, u = pcall(World.spawn_unit, world, spec[1], Vector3(x, y, z), rot_norm_to_quat(rot_norm))
			if not ok or not u then
				G.proj_bad[pid] = true
				return
			end
			G.puppet_units[u] = true
			destroy_actors(u)
			local is_area = math.floor(pflags / 2) % 2 == 1
			if is_area then
				pcall(Unit.flow_event, u, "on_field_start")
			else
				pcall(Unit.flow_event, u, "set_thrown")
			end
			pr = {
				pid = pid, unit = u, is_area = is_area,
				x = x, y = y, z = z, tx = x, ty = y, tz = z,
				rot = rot_norm % 1.0, trot = rot_norm % 1.0,
			}
			G.projectiles[pid] = pr
		end
		local dx, dy, dz = x - pr.tx, y - pr.ty, z - pr.tz
		if math.sqrt(dx * dx + dy * dy + dz * dz) > 8.0 then
			pr.x, pr.y, pr.z = x, y, z
		end
		pr.tx, pr.ty, pr.tz = x, y, z
		pr.trot = rot_norm % 1.0
		pr.seen = true
	end

	-- ---------------------------------------------------------------- 场景道具（战备光柱 / 空投仓砸落 / 撤离信标）
	local function update_prop(world, ppid, prop_id, x, y, z, rot_norm, timer, kind)
		local pp = G.props[ppid]
		if not pp then
			if G.prop_bad[ppid] then return end
			local path = PROP_BY_ID[prop_id]
			if not path then return end
			local ok, u = pcall(World.spawn_unit, world, path, Vector3(x, y, z), rot_norm_to_quat(rot_norm))
			if not ok or not u then
				G.prop_bad[ppid] = true
				return
			end
			G.puppet_units[u] = true
			destroy_actors(u)
			if kind == 3 then
				pcall(Unit.flow_event, u, "set_hellpod_spawn")
			end
			pp = {
				id = ppid, unit = u, kind = kind, timer = timer,
				x = x, y = y, z = z, tx = x, ty = y, tz = z,
				rot = rot_norm % 1.0, trot = rot_norm % 1.0,
			}
			G.props[ppid] = pp
		end
		if math.abs(x - pp.tx) > 6.0 or math.abs(y - pp.ty) > 6.0 or math.abs(z - pp.tz) > 15.0 then
			pp.x, pp.y, pp.z = x, y, z
		end
		pp.tx, pp.ty, pp.tz = x, y, z
		pp.trot = rot_norm % 1.0
		pp.timer = timer
		pp.kind = kind
		pp.seen = true
	end

	-- ---------------------------------------------------------------- 独立事件环形队列消费（v4）
	local function poll_events(st, world)
		if not G.active then return end
		local t = G.mb
		local head = math.floor(t[EVRING0] or 0)
		if head <= G.ev_seq then return end
		if head - G.ev_seq > EVRING_CAP then G.ev_seq = head - EVRING_CAP end
		for seq_i = G.ev_seq + 1, head do
			local slot = ((seq_i - 1) % EVRING_CAP)
			local base = EVRING0 + 1 + slot * EVRING_STRIDE
			if math.floor(t[base] or 0) == seq_i then
				local ek = math.floor(t[base + 1] or 0)
				if ek == 1 and st.effect_manager and st.effect_manager.spawn_tracer then
					-- TRACER
					local sx, sy, sz = t[base + 2], t[base + 3], t[base + 4]
					local tx, ty, tz = t[base + 5], t[base + 6], t[base + 7]
					local tr_name = TRACER_BY_ID[math.floor(t[base + 8] or 1)] or "rifle_tracer"
					local bounce = (math.floor(t[base + 9] or 0) == 1)
					local svec, tvec = Vector3(sx, sy, sz), Vector3(tx, ty, tz)
					local dvec = svec - tvec
					local nrm = Vector3.length(dvec) > 0.01 and Vector3.normalize(dvec) or Vector3(0, 0, 1)
					pcall(st.effect_manager.spawn_tracer, st.effect_manager, tr_name, svec, tvec, bounce, nrm, bounce)
				elseif ek == 2 then
					-- EXPLOSION（真实 effect + 真实 3D audio）
					local x, y, z = t[base + 2], t[base + 3], t[base + 4]
					local fx = read_str_slot(t[base + 6])
					if not effect_safe(fx) then fx = "effects/wep_impactgrenade_explosion" end
					pcall(World.create_particles, world, fx, Vector3(x, y, z))
					local snd = read_str_slot(t[base + 7])
					if sound_safe(snd) then
						pcall(function() TimpaniWorld.trigger_event(World.timpani_world(world), snd, Vector3(x, y, z)) end)
					end
				elseif ek == 3 then
					-- ANIM 直通（真实怪物/潜兵动作事件）
					local tid = t[base + 2]
					local is_enemy = math.floor(t[base + 3] or 0) == 1
					local aname = read_str_slot(t[base + 4]) or "melee"
					if is_enemy then
						local e = G.enemies[tid]
						if e and Unit.alive(e.unit) and try_anim(e.unit, aname) then
							e.real_anim_hold = 0.55
							e.anim_state = "real"
						end
					else
						local p = G.players[tid]
						if p and Unit.alive(p.unit) and not p.hidden and try_anim(p.unit, aname) then
							p.real_anim_hold = 0.45
							p.anim_upper = aname
						end
					end
				elseif ek == 4 then
					-- 3D SOUND
					local x, y, z = t[base + 2], t[base + 3], t[base + 4]
					local snd = read_str_slot(t[base + 5])
					if sound_safe(snd) then
						pcall(function() TimpaniWorld.trigger_event(World.timpani_world(world), snd, Vector3(x, y, z)) end)
					end
				elseif ek == 5 then
					-- PARTICLE
					local x, y, z = t[base + 2], t[base + 3], t[base + 4]
					local fx = read_str_slot(t[base + 5])
					if effect_safe(fx) then
						pcall(World.create_particles, world, fx, Vector3(x, y, z))
					end
				elseif ek == 6 then
					-- KILLFEED 实时击杀/死亡播报条
					local col_id = math.floor(t[base + 2] or 1)
					local txt = read_str_slot(t[base + 3])
					if txt and txt ~= "" then
						table.insert(G.killfeed, 1, { text = txt, col = KF_COLORS[col_id] or KF_COLORS[1], ttl = 8.0 })
						while #G.killfeed > 5 do table.remove(G.killfeed) end
					end
				end
			end
		end
		G.ev_seq = head
	end

	-- ---------------------------------------------------------------- 局内原版风格 HUD + 战备栏 + 光柱标签 + Killfeed
	local function draw_replay_hud(st, world)
		if not G.active then return end
		local gui = ensure_screen_gui(world)
		if not gui then return end

		local sw, sh = Application.resolution()
		if st.world_proxy then
			pcall(function()
				local vp = st.world_proxy:default_viewport()
				if vp and vp.window then
					local w, h = vp:window()
					if w and w > 100 and h and h > 100 then sw, sh = w, h end
				end
			end)
		end
		if not sw or sw <= 0 then sw, sh = 1280, 720 end
		local scale = math.min(sw / 1280.0, sh / 720.0)
		local font = G.gui_has_chat and "fonts/chat" or (FontSettings and FontSettings.fonts and FontSettings.fonts.body and FontSettings.fonts.body.font) or "fonts/chat"
		local mat = G.gui_has_chat and "chat" or (FontSettings and FontSettings.fonts and FontSettings.fonts.body and FontSettings.fonts.body.material) or "chat"
		local cam = rawget(_G, "CameraManager")

		-- 1. 左上角回放时间/目标状态栏
		local hm = G.hud_meta
		local mm = math.floor(math.max(0, hm.gt) / 60)
		local ss = math.max(0, hm.gt) % 60
		local ptag = hm.paused and " [PAUSED]" or (hm.rate ~= 1.0 and string.format(" [%.2gx]", hm.rate) or "")
		local top_txt = string.format("REPLAY  %02d:%04.1f%s  |  OBJ %d/%d%s",
			mm, ss, ptag, hm.obj_d, hm.obj_t, hm.ext == 1 and "  [EXTRACT]" or "")
		local bx, by = 18 * scale, sh - 46 * scale
		pcall(Gui.rect, gui, Vector3(bx, by, 50), Vector2(375 * scale, 30 * scale), Color(185, 12, 18, 28))
		pcall(Gui.rect, gui, Vector3(bx, by, 51), Vector2(4 * scale, 30 * scale), Color(255, 56, 189, 248))
		pcall(Gui.text, gui, top_txt, font, math.floor(16 * scale), mat, Vector3(bx + 12 * scale, by + 7 * scale, 52), Color(255, 230, 237, 247))

		-- 2. 右上角实时击杀/死亡播报条（Killfeed）
		local kf_w = 430 * scale
		local kf_h = 26 * scale
		local kf_x = sw - kf_w - 18 * scale
		local kf_y0 = sh - 44 * scale
		for i = 1, #G.killfeed do
			local kf = G.killfeed[i]
			local ky = kf_y0 - (i - 1) * (kf_h + 5 * scale)
			local alpha_f = math.min(1.0, kf.ttl / 1.5)
			local a_bg = math.floor(195 * alpha_f)
			local a_fg = math.floor(255 * alpha_f)
			local c = kf.col
			pcall(Gui.rect, gui, Vector3(kf_x, ky, 55), Vector2(kf_w, kf_h), Color(a_bg, 12, 16, 26))
			pcall(Gui.rect, gui, Vector3(kf_x, ky, 56), Vector2(4 * scale, kf_h), Color(a_fg, c[1], c[2], c[3]))
			pcall(Gui.text, gui, kf.text, font, math.floor(14 * scale), mat, Vector3(kf_x + 11 * scale, ky + 6 * scale, 57), Color(a_fg, c[1], c[2], c[3]))
		end

		-- 3. 3D 战备信标光柱 & 空投仓落地倒计时投影
		if cam and cam.world_to_screen then
			for _, pp in pairs(G.props) do
				if pp.kind == 1 or pp.kind == 2 or pp.kind == 4 then
					local ok1, sp0 = pcall(cam.world_to_screen, cam, Vector3(pp.x, pp.y, pp.z + 0.3))
					local ok2, sp1 = pcall(cam.world_to_screen, cam, Vector3(pp.x, pp.y, pp.z + 18.0))
					if ok1 and sp0 and sp0.y > 0 and sp0.x >= 0 and sp0.x <= sw and sp0.z >= 0 and sp0.z <= sh then
						local bcol = (pp.kind == 1) and Color(200, 239, 68, 68)
							or (pp.kind == 4) and Color(210, 250, 204, 21)
							or Color(200, 56, 189, 248)
						local bh = (ok2 and sp1 and sp1.z > sp0.z) and math.min(360 * scale, sp1.z - sp0.z) or (160 * scale)
						pcall(Gui.rect, gui, Vector3(sp0.x - 2 * scale, sp0.z, 35), Vector2(4 * scale, bh), bcol)
						if pp.timer and pp.timer > 0.05 then
							local ttag = string.format("%.1fs", pp.timer)
							pcall(Gui.text, gui, ttag, font, math.floor(13 * scale), mat, Vector3(sp0.x + 6 * scale, sp0.z + 4 * scale, 36), bcol)
						end
					end
				end
			end
		end

		-- 4. 底部 4 人原版风格卡片（含真实昵称 + 血/盾 + 武器弹药 + 4 格战备冷却条）
		local plist = {}
		for _, p in pairs(G.players) do plist[#plist + 1] = p end
		table.sort(plist, function(a, b)
			if a.slot ~= b.slot then return a.slot < b.slot end
			return a.uid < b.uid
		end)

		local card_w = 272 * scale
		local card_h = 98 * scale
		local gap = 12 * scale
		local n = math.min(#plist, 4)
		local total_w = n * card_w + math.max(0, n - 1) * gap
		local start_x = (sw - total_w) * 0.5
		local card_y = 14 * scale

		for idx = 1, n do
			local p = plist[idx]
			local col = SLOT_COLORS[((idx - 1) % 4) + 1]
			local is_loc = (p.flags % 2) == 1
			local is_dn = math.floor(p.flags / 2) % 2 == 1
			local is_dead = math.floor(p.flags / 4) % 2 == 1
			local pname = G.names[p.uid] or (is_loc and ("P" .. idx .. " [LOCAL]") or ("P" .. idx))

			local cx = start_x + (idx - 1) * (card_w + gap)
			pcall(Gui.rect, gui, Vector3(cx, card_y, 50), Vector2(card_w, card_h), Color(200, 11, 16, 26))
			pcall(Gui.rect, gui, Vector3(cx, card_y + card_h - 4 * scale, 51), Vector2(card_w, 4 * scale), Color(255, col[1], col[2], col[3]))

			local badge = is_dead and "KIA" or (is_dn and "DOWNED" or (p.veh > 0 and "VEH" or ""))
			local name_col = is_dead and Color(255, 239, 68, 68) or Color(255, 245, 248, 255)
			pcall(Gui.text, gui, pname, font, math.floor(15 * scale), mat, Vector3(cx + 10 * scale, card_y + card_h - 23 * scale, 52), name_col)
			if badge ~= "" then
				local bcol = is_dead and Color(255, 248, 113, 113) or Color(255, 250, 204, 21)
				pcall(Gui.text, gui, badge, font, math.floor(12 * scale), mat, Vector3(cx + card_w - 60 * scale, card_y + card_h - 22 * scale, 52), bcol)
			end

			local bar_x = cx + 10 * scale
			local bar_w = card_w - 20 * scale
			local bar_y = card_y + 54 * scale
			local bar_h = 10 * scale
			local mhp = math.max(1, p.mhp or 100)
			local hp_frac = math.max(0, math.min(1, (p.hp or 0) / mhp))
			pcall(Gui.rect, gui, Vector3(bar_x, bar_y, 51), Vector2(bar_w, bar_h), Color(210, 35, 42, 56))
			local hp_col = is_dn and Color(255, 249, 115, 22)
				or (hp_frac > 0.5 and Color(255, 34, 197, 94))
				or (hp_frac > 0.25 and Color(255, 250, 204, 21))
				or Color(255, 239, 68, 68)
			pcall(Gui.rect, gui, Vector3(bar_x, bar_y, 52), Vector2(bar_w * hp_frac, bar_h), hp_col)

			if p.sh and p.sh > 0.5 then
				local sh_frac = math.max(0, math.min(1, p.sh / 100.0))
				pcall(Gui.rect, gui, Vector3(bar_x, bar_y + bar_h + 2 * scale, 52), Vector2(bar_w * sh_frac, 4 * scale), Color(255, 56, 189, 248))
			end

			local wp_txt = p.wp_label or "AR-19"
			local ammo_txt = (p.mag and p.mag > 0) and string.format("%d / %d", math.floor(p.rnd + 0.5), math.floor(p.mag + 0.5)) or ""
			pcall(Gui.text, gui, wp_txt, font, math.floor(12 * scale), mat, Vector3(bar_x, card_y + 34 * scale, 52), Color(255, 186, 204, 224))
			if ammo_txt ~= "" then
				pcall(Gui.text, gui, ammo_txt, font, math.floor(12 * scale), mat, Vector3(cx + card_w - 64 * scale, card_y + 34 * scale, 52), Color(255, 250, 204, 21))
			end

			-- 4 格战备状态条
			local sgs = G.strats[p.uid]
			local sw_box = (bar_w - 9 * scale) / 4
			local sy_box = card_y + 8 * scale
			local sh_box = 20 * scale
			for si = 1, 4 do
				local sx = bar_x + (si - 1) * (sw_box + 3 * scale)
				local sg = sgs and sgs[si]
				if sg then
					local ready = (sg[2] or 0) <= 0.1 and (sg[3] ~= 0)
					local bg = ready and Color(200, 20, 48, 68) or Color(190, 28, 32, 44)
					local fg = ready and Color(255, 186, 230, 253) or Color(255, 148, 163, 184)
					pcall(Gui.rect, gui, Vector3(sx, sy_box, 51), Vector2(sw_box, sh_box), bg)
					local lbl = ready and sg[1] or string.format("%ds", math.ceil(sg[2] or 0))
					if sg[3] == 0 then lbl = "x0" end
					pcall(Gui.text, gui, lbl, font, math.floor(10 * scale), mat, Vector3(sx + 3 * scale, sy_box + 4 * scale, 52), fg)
				else
					pcall(Gui.rect, gui, Vector3(sx, sy_box, 51), Vector2(sw_box, sh_box), Color(130, 20, 26, 38))
				end
			end

			-- 头顶名牌
			if not is_dead and cam and cam.world_to_screen then
				local okp, sp = pcall(cam.world_to_screen, cam, Vector3(p.x, p.y, p.z + 2.25))
				if okp and sp and sp.y > 0 and sp.x >= 0 and sp.x <= sw and sp.z >= 40 and sp.z <= sh - 20 then
					local nx = sp.x - 42 * scale
					local ny = sp.z
					pcall(Gui.rect, gui, Vector3(nx - 4 * scale, ny - 3 * scale, 40), Vector2(96 * scale, 22 * scale), Color(155, 10, 15, 24))
					pcall(Gui.text, gui, pname, font, math.floor(13 * scale), mat, Vector3(nx, ny, 41), Color(255, col[1], col[2], col[3]))
					pcall(Gui.rect, gui, Vector3(nx - 4 * scale, ny - 6 * scale, 41), Vector2(96 * scale * hp_frac, 3 * scale), hp_col)
				end
			end
		end
	end

	-- ---------------------------------------------------------------- Seqlock 读帧（v4）
	local function apply_snapshot(st, world, snap)
		local cmd = math.floor(snap[8] or 0)
		if cmd == 0 then
			set_active(st, world, false)
			return
		end

		local h_seed = math.floor(snap[29] or -1)
		local cur_seed = st and st.generated_level and st.generated_level.seed or -1
		if not G.active then
			if is_multiplayer() then return end
			if h_seed ~= -1 and cur_seed ~= -1 and h_seed ~= cur_seed then return end
			set_active(st, world, true)
			if not G.active then return end
		end

		local want_cam = (cmd == 2) and "free" or "replay"
		if want_cam ~= G.cam_mode then
			G.cam_mode = want_cam
			local cam = rawget(_G, "CameraManager")
			if cam and G.active then
				pcall(cam.set_state, cam, want_cam == "free" and "free" or "static")
			end
		end

		local gx, gy, spin, dist = snap[9], snap[10], snap[11], snap[12]
		local cx, cy, cz, ang_s = snap[13], snap[14], snap[15], snap[16]
		local np = math.min(8, math.max(0, math.floor(snap[17] or 0)))
		local ne = math.min(80, math.max(0, math.floor(snap[18] or 0)))
		local nv = math.min(16, math.max(0, math.floor(snap[19] or 0)))
		local npj = math.min(32, math.max(0, math.floor(snap[20] or 0)))
		local npp = math.min(24, math.max(0, math.floor(snap[21] or 0)))

		local cur_gt = snap[23] or 0
		local seek_jump = math.abs(cur_gt - G.last_frame_gt) > 0.6
		G.last_frame_gt = cur_gt
		G.hud_meta.gt = cur_gt
		G.hud_meta.obj_d = math.floor(snap[24] or 0)
		G.hud_meta.obj_t = math.floor(snap[25] or 0)
		G.hud_meta.ext = math.floor(snap[26] or 0)
		G.hud_meta.rate = snap[27] or 1.0
		G.hud_meta.paused = (math.floor(snap[28] or 0) == 1)
		G.hud_meta.raycast_z = (math.floor(snap[30] or 0) % 2 == 1)

		if seek_jump then
			for i = #G.dead_keep, 1, -1 do
				safe_destroy(world, G.dead_keep[i].unit)
				table.remove(G.dead_keep, i)
			end
			G.killfeed = {}
		end

		local exact_cam = (ang_s or 0) > 0
		local ang_deg = math.abs(ang_s or 65)
		if ang_deg < 10 then ang_deg = 65 end
		if gx ~= 0 or gy ~= 0 or exact_cam then
			G.cam_target = {
				gx = gx, gy = gy, spin = spin ~= 0 and spin or -45,
				dist = dist > 5 and dist or 17,
				cx = cx, cy = cy, cz = cz, angle = ang_deg, exact = exact_cam,
			}
		end

		local has_frame = (np > 0 or ne > 0 or nv > 0 or npj > 0 or npp > 0)
		if has_frame then
			for _, p in pairs(G.players) do p.seen = false end
			for _, e in pairs(G.enemies) do e.seen = false end
			for _, v in pairs(G.vehicles) do v.seen = false end
			for _, pr in pairs(G.projectiles) do pr.seen = false end
			for _, pp in pairs(G.props) do pp.seen = false end
		end

		local idx = DATA0
		for _ = 1, np do
			update_player(
				world,
				snap[idx], snap[idx + 1], snap[idx + 2], snap[idx + 3],
				snap[idx + 4], snap[idx + 5], snap[idx + 6], snap[idx + 7],
				snap[idx + 8], snap[idx + 9], snap[idx + 10], snap[idx + 11],
				snap[idx + 12], snap[idx + 13], snap[idx + 14], snap[idx + 15],
				snap[idx + 16], snap[idx + 17]
			)
			idx = idx + 18
		end

		for _ = 1, ne do
			update_enemy(
				world,
				snap[idx], snap[idx + 1], snap[idx + 2], snap[idx + 3], snap[idx + 4],
				snap[idx + 5], snap[idx + 6], snap[idx + 7], snap[idx + 8], seek_jump
			)
			idx = idx + 9
		end

		for _ = 1, nv do
			update_vehicle(
				world,
				snap[idx], snap[idx + 1], snap[idx + 2], snap[idx + 3], snap[idx + 4],
				snap[idx + 5], snap[idx + 6]
			)
			idx = idx + 9
		end

		for _ = 1, npj do
			update_projectile(
				world,
				snap[idx], snap[idx + 1], snap[idx + 2], snap[idx + 3], snap[idx + 4],
				snap[idx + 5], snap[idx + 6]
			)
			idx = idx + 7
		end

		for _ = 1, npp do
			update_prop(
				world,
				snap[idx], snap[idx + 1], snap[idx + 2], snap[idx + 3], snap[idx + 4],
				snap[idx + 5], snap[idx + 6], snap[idx + 7]
			)
			idx = idx + 8
		end

		if has_frame then
			for uid, p in pairs(G.players) do
				if not p.seen then
					for _, sub in ipairs(p.subs or {}) do safe_destroy(world, sub) end
					safe_destroy(world, p.wp_unit)
					safe_destroy(world, p.unit)
					G.players[uid] = nil
				end
			end
			for eid, e in pairs(G.enemies) do
				if not e.seen then
					safe_destroy(world, e.unit)
					G.enemies[eid] = nil
				end
			end
			for vid, v in pairs(G.vehicles) do
				if not v.seen then
					safe_destroy(world, v.turret_unit)
					safe_destroy(world, v.unit)
					G.vehicles[vid] = nil
				end
			end
			for pid, pr in pairs(G.projectiles) do
				if not pr.seen then
					safe_destroy(world, pr.unit)
					G.projectiles[pid] = nil
				end
			end
			for ppid, pp in pairs(G.props) do
				if not pp.seen then
					safe_destroy(world, pp.unit)
					G.props[ppid] = nil
				end
			end
		end
	end

	local function poll_mailbox(st, world)
		poll_meta(world)
		local t = G.mb
		local s1 = t[6]
		if type(s1) ~= "number" or s1 <= 0 or s1 == G.seq then return end

		local snap = G.snap
		for i = 8, 30 do snap[i] = t[i] end
		local np = math.min(8, math.max(0, math.floor(snap[17] or 0)))
		local ne = math.min(80, math.max(0, math.floor(snap[18] or 0)))
		local nv = math.min(16, math.max(0, math.floor(snap[19] or 0)))
		local npj = math.min(32, math.max(0, math.floor(snap[20] or 0)))
		local npp = math.min(24, math.max(0, math.floor(snap[21] or 0)))
		local last_idx = DATA0 + np * 18 + ne * 9 + nv * 9 + npj * 7 + npp * 8 - 1
		if last_idx >= EVRING0 then return end
		for i = DATA0, last_idx do snap[i] = t[i] end
		if t[6] ~= s1 then return end

		G.seq = s1
		G.since_rx = 0
		t[7] = s1

		local ok, err = pcall(apply_snapshot, st, world, snap)
		if not ok then log_err(err) end
	end

	-- ---------------------------------------------------------------- 60fps 渲染推进
	local function step_render(st, world, dt)
		if not G.active then return end
		if st.hud and st.hud.hidden == false then st.hud.hidden = true end

		G.sweep_t = G.sweep_t + dt
		if G.sweep_t >= 0.5 then
			G.sweep_t = 0
			sweep_real_enemies(st)
		end

		for i = #G.killfeed, 1, -1 do
			G.killfeed[i].ttl = G.killfeed[i].ttl - dt
			if G.killfeed[i].ttl <= 0 then table.remove(G.killfeed, i) end
		end

		local stale = G.since_rx > 0.15
		local alpha = math.min(1.0, 1.0 - math.exp(-36.0 * dt))
		local fast_alpha = math.min(1.0, 1.0 - math.exp(-48.0 * dt))

		for _, p in pairs(G.players) do
			p.age = p.age + dt
			if p.real_anim_hold and p.real_anim_hold > 0 then p.real_anim_hold = p.real_anim_hold - dt end
			if stale then
				p.speed = p.speed * math.exp(-12.0 * dt)
				set_var(p.unit, p.spd_idx, p.speed)
			end
			p.x = p.x + (p.tx - p.x) * alpha
			p.y = p.y + (p.ty - p.y) * alpha
			p.z = p.z + (p.tz - p.z) * alpha
			p.fx = p.fx + (p.tfx - p.fx) * alpha
			p.fy = p.fy + (p.tfy - p.fy) * alpha
			local f = Vector3(p.fx, p.fy, 0)
			if Vector3.length(f) < 0.01 then f = Vector3(0, 1, 0) else f = Vector3.normalize(f) end
			if Unit.alive(p.unit) then
				pcall(Unit.set_local_position, p.unit, 0, Vector3(p.x, p.y, p.z))
				pcall(Unit.set_local_rotation, p.unit, 0, Quaternion.look(f, Vector3.up()))
			end
		end

		for _, e in pairs(G.enemies) do
			e.g_age = (e.g_age or 0) + dt
			if e.atk_hold and e.atk_hold > 0 then e.atk_hold = e.atk_hold - dt end
			if e.real_anim_hold and e.real_anim_hold > 0 then e.real_anim_hold = e.real_anim_hold - dt end
			if stale then set_var(e.unit, e.spd_idx, 0) end
			e.x = e.x + (e.tx - e.x) * alpha
			e.y = e.y + (e.ty - e.y) * alpha
			e.z = e.z + (e.tz - e.z) * alpha
			e.rot = (e.rot + shortest_norm_delta(e.rot, e.trot) * alpha) % 1.0
			if Unit.alive(e.unit) then
				pcall(Unit.set_local_position, e.unit, 0, Vector3(e.x, e.y, e.z))
				pcall(Unit.set_local_rotation, e.unit, 0, rot_norm_to_quat(e.rot))
			end
		end

		for _, v in pairs(G.vehicles) do
			v.age = v.age + dt
			v.x = v.x + (v.tx - v.x) * alpha
			v.y = v.y + (v.ty - v.y) * alpha
			v.z = v.z + (v.tz - v.z) * alpha
			v.rot = (v.rot + shortest_norm_delta(v.rot, v.trot) * alpha) % 1.0
			v.turret_rot = (v.turret_rot + shortest_norm_delta(v.turret_rot, v.turret_trot) * alpha) % 1.0
			if Unit.alive(v.unit) then
				pcall(Unit.set_local_position, v.unit, 0, Vector3(v.x, v.y, v.z))
				pcall(Unit.set_local_rotation, v.unit, 0, rot_norm_to_quat(v.rot))
				if v.rot_node then
					local rel = (v.turret_rot - v.rot) % 1.0
					pcall(Unit.set_local_rotation, v.unit, v.rot_node, rot_norm_to_quat(rel))
				end
			end
			if v.turret_unit and Unit.alive(v.turret_unit) then
				pcall(Unit.set_local_position, v.turret_unit, 0, Vector3(v.x, v.y, v.z + v.turret_z))
				pcall(Unit.set_local_rotation, v.turret_unit, 0, rot_norm_to_quat(v.turret_rot))
			end
		end

		for _, pr in pairs(G.projectiles) do
			pr.x = pr.x + (pr.tx - pr.x) * fast_alpha
			pr.y = pr.y + (pr.ty - pr.y) * fast_alpha
			pr.z = pr.z + (pr.tz - pr.z) * fast_alpha
			pr.rot = (pr.rot + shortest_norm_delta(pr.rot, pr.trot) * fast_alpha) % 1.0
			if Unit.alive(pr.unit) then
				pcall(Unit.set_local_position, pr.unit, 0, Vector3(pr.x, pr.y, pr.z))
				pcall(Unit.set_local_rotation, pr.unit, 0, rot_norm_to_quat(pr.rot))
			end
		end

		for _, pp in pairs(G.props) do
			pp.x = pp.x + (pp.tx - pp.x) * fast_alpha
			pp.y = pp.y + (pp.ty - pp.y) * fast_alpha
			pp.z = pp.z + (pp.tz - pp.z) * fast_alpha
			pp.rot = (pp.rot + shortest_norm_delta(pp.rot, pp.trot) * alpha) % 1.0
			if Unit.alive(pp.unit) then
				pcall(Unit.set_local_position, pp.unit, 0, Vector3(pp.x, pp.y, pp.z))
				pcall(Unit.set_local_rotation, pp.unit, 0, rot_norm_to_quat(pp.rot))
			end
		end

		for i = #G.dead_keep, 1, -1 do
			local d = G.dead_keep[i]
			d.ttl = d.ttl - dt
			if d.ttl <= 0 then
				safe_destroy(world, d.unit)
				table.remove(G.dead_keep, i)
			elseif d.ttl < 0.35 and Unit.alive(d.unit) then
				local p0 = Unit.local_position(d.unit, 0)
				local sink = (0.35 - d.ttl) * 2.0
				pcall(Unit.set_local_position, d.unit, 0, Vector3(p0.x, p0.y, (d.z0 or p0.z) - sink))
			end
		end

		-- 精确 6DoF 镜头（优先用新录像 CameraManager.position + follow_spin/angle，老录像回退公式）
		local cam = rawget(_G, "CameraManager")
		if cam and G.cam_mode == "replay" and G.cam_target then
			local c = G.cam_target
			local spin = math.rad(c.spin or -45)
			local ang = math.rad(c.angle or 65)
			local dist = c.dist or 17
			cam.follow_spin = spin
			cam.follow_angle = ang
			cam.follow_distance = dist
			cam.ignore_level_bounds = true
			if cam.state ~= "static" then pcall(cam.set_state, cam, "static") end
			local target
			if c.exact then
				target = Vector3(c.cx, c.cy, c.cz)
			else
				local q_spin = Quaternion(Vector3(0, 0, 1), spin)
				local q_rot = Quaternion.multiply(q_spin, Quaternion(Vector3(-1, 0, 0), ang))
				target = Vector3(c.gx, c.gy, 0) + Quaternion.rotate(q_rot, Vector3(0, -dist, 0))
			end
			local cur = cam.position and Vector3Aux.unbox(cam.position) or target
			if Vector3.distance(cur, target) > 10.0 then
				pcall(cam.set_position, cam, target)
			else
				local ca = math.min(1.0, 1.0 - math.exp(-20.0 * dt))
				pcall(cam.set_position, cam, Vector3(
					cur.x + (target.x - cur.x) * ca,
					cur.y + (target.y - cur.y) * ca,
					cur.z + (target.z - cur.z) * ca
				))
			end
		end

		draw_replay_hud(st, world)
	end

	local function tick(dt)
		if G.log_t > 0 then G.log_t = G.log_t - dt end
		local st, world = game_ctx()
		if not st then
			if G.active then
				G.active = false
				G.players, G.enemies, G.vehicles = {}, {}, {}
				G.projectiles, G.props, G.dead_keep = {}, {}, {}
				G.enemy_bad, G.proj_bad, G.prop_bad, G.puppet_units = {}, {}, {}, {}
				G.saved_real, G.saved_spawners, G.killfeed = {}, nil, {}
				G.cam_saved, G.cam_target, G.hud_was_hidden = nil, nil, nil
				G.screen_gui, G.screen_gui_world, G.gui_has_chat = nil, nil, nil
			end
			G.status_t = G.status_t + dt
			if G.status_t >= 0.5 then G.status_t = 0; write_status(nil) end
			return
		end

		poll_mailbox(st, world)
		poll_events(st, world)

		if G.active then
			G.since_rx = G.since_rx + dt
			if G.since_rx > 3.0 then
				log_err("watchdog timeout (3s without heartbeat), exiting replay")
				set_active(st, world, false)
			end
		end

		step_render(st, world, dt)

		G.status_t = G.status_t + dt
		if G.status_t >= 0.35 then
			G.status_t = 0
			write_status(st)
		end
	end

	local wm = rawget(_G, "WorldManager")
	if type(wm) == "table" and type(wm.update) == "function" and wm.update ~= G.wrapped then
		local orig = wm.update
		G.wrapped = function(self, dt, ...)
			pcall(tick, type(dt) == "number" and dt or 0.016)
			return orig(self, dt, ...)
		end
		wm.update = G.wrapped
	end
end
