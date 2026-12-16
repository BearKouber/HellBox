-- [better loadout menu] 「更好的战略配备」核心注册、选装备界面重做、副武器/手雷分离与出生发装。
-- 由 build.py 追加到 character_state_machine 末尾，位于 host_loadout_menu.lua 之后、better_perks.lua 之前。
--
-- 设计原则：
--   1. 只在「更好的战略配备」（HellBoxPlay.is_better_loadout / is_better_loadout_live）开启且非试炼场时接管；
--      关闭后 100% 恢复原版界面与原版装备，不污染原版存档。
--   2. 严格遵循原版 DLC 与解锁检测（DlcSettings.can_use + 游戏原生 available_items.perks），
--      未拥有 DLC 或未解锁的副武器/手雷不可选用。
--   3. 不改原版 m.loadout_menu 的 7 项结构，新增的副武器 / 手雷焦点与子菜单独立挂在 m.hb_bl，
--      并排画在主武器与战略配备之间；支持键鼠、手柄、预设 1/2/3、随机配装、以及房主定配装锁定。
--   4. 选中的 3 个新天赋（装填大师 / 机动车驾驶证 / 我很神秘）存在本地 hellbox/better-loadout.txt，
--      原版存档格暂用合法原版天赋占位，出生时屏蔽占位天赋并启用真实新天赋，关 Mod 绝不崩档。
--   5. 通过 SteamLobby.set_member_data("hb_perk", ...) 向房主与队友同步本机玩家真实天赋。
do
	local BL = BetterLoadout or {}

	BetterLoadout = BL

	local function log(msg)
		if rawget(_G, "HellBoxLog") then
			pcall(HellBoxLog, "better_loadout", tostring(msg))
		end
	end

	local function hb_dir()
		local appdata = os.getenv and os.getenv("APPDATA")

		return appdata and (appdata .. "/Arrowhead/Helldivers/hellbox/")
	end

	local function now_sec_bl()
		local app = rawget(_G, "Application")

		if type(app) == "table" and type(app.time_since_launch) == "function" then
			local ok, t = pcall(app.time_since_launch)

			if ok and type(t) == "number" then
				return t
			end
		end

		return os.clock and os.clock() or 0
	end

	-- 客机中途加入时第一时间同步房间门禁与房主玩法，避免等 0.5s~3s 轮询导致选装备首帧退回原版
	local function refresh_guest_sync()
		local gate = rawget(_G, "HellBoxRoomGate")

		if type(gate) == "table" and type(gate.ok) == "function" then
			pcall(gate.ok)
		end

		local hp = rawget(_G, "HellBoxPlay")

		if type(hp) == "table" and type(hp.refresh_role) == "function" then
			pcall(hp.refresh_role)
		end

		local hl = rawget(_G, "HellBoxHostLoadout")

		if type(hl) == "table" and type(hl.refresh) == "function" then
			pcall(hl.refresh, 0)
		end
	end

	local function ensure_lobby_role_fresh(hp)
		if type(hp) ~= "table" or type(hp.refresh_role) ~= "function" then
			return
		end

		if hp.role == nil or hp.role == "none" then
			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby

			if type(lobby) == "table" and lobby.lobby then
				pcall(hp.refresh_role)
			end
		end
	end

	function BL.is_split_live()
		local hp = rawget(_G, "HellBoxPlay")

		if type(hp) ~= "table" or type(hp.is_better_loadout_live) ~= "function" then
			return false
		end

		ensure_lobby_role_fresh(hp)

		return hp.is_better_loadout_live() == true
	end

	function BL.is_split_game()
		local hp = rawget(_G, "HellBoxPlay")

		if not (type(hp) == "table" and type(hp.is_better_loadout) == "function" and hp.is_better_loadout() == true) then
			return false
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and type(sm.get_current_state) == "function" and sm:get_current_state()

		if type(st) == "table" and st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			return false
		end

		return true
	end

	-- 兼容旧接口名：is_active_live / is_active_game 代表纯「出击槽位拆分」门控
	BL.is_active_live = BL.is_split_live
	BL.is_active_game = BL.is_split_game

	-- 「更好的战备平衡」官方修正参数门控：
	--   1) 首选 CustomModifiersMod.param_on("better_gear_balance")（已过 HellBoxRoomGate 门禁）；
	--   2) 客机中途加入快速通道：若房主在 Steam 大厅卡片列表里已广播 off_better_gear_balance，
	--      直接识别为开启，无需干等 1.5~3 秒的 play.py -> data-live.txt -> data_live.lua 落盘回路。
	function BL.is_balance_live()
		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) == "table" and type(cm.param_on) == "function" then
			local ok, on = pcall(cm.param_on, "better_gear_balance")

			if ok and on == true then
				return true
			end
		end

		local hp = rawget(_G, "HellBoxPlay")

		if type(hp) == "table" then
			ensure_lobby_role_fresh(hp)

			if hp.role == "guest" and not hp.off and (type(hp.cfg) ~= "table" or hp.cfg.follow ~= false) then
				local gate = rawget(_G, "HellBoxRoomGate")
				local plain = false

				if type(gate) == "table" and type(gate.plain_guest) == "function" then
					local ok_p, yes = pcall(gate.plain_guest)

					plain = ok_p and yes == true
				end

				if not plain and type(hp.host_cmod_cards) == "string" and hp.host_cmod_cards:find("off_better_gear_balance", 1, true) then
					return true
				end
			end
		end

		return false
	end

	function BL.is_balance_game()
		if not BL.is_balance_live() then
			return false
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and type(sm.get_current_state) == "function" and sm:get_current_state()

		if type(st) == "table" and st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			return false
		end

		return true
	end

	-- 「更好的怪物平衡」官方修正参数门控（与 better_gear_balance 独立解耦，同样走 HellBoxRoomGate + 客机大厅卡片快速通道）
	function BL.is_enemy_balance_live()
		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) == "table" and type(cm.param_on) == "function" then
			local ok, on = pcall(cm.param_on, "better_enemy_balance")

			if ok and on == true then
				return true
			end
		end

		local hp = rawget(_G, "HellBoxPlay")

		if type(hp) == "table" then
			ensure_lobby_role_fresh(hp)

			if hp.role == "guest" and not hp.off and (type(hp.cfg) ~= "table" or hp.cfg.follow ~= false) then
				local gate = rawget(_G, "HellBoxRoomGate")
				local plain = false

				if type(gate) == "table" and type(gate.plain_guest) == "function" then
					local ok_p, yes = pcall(gate.plain_guest)

					plain = ok_p and yes == true
				end

				if not plain and type(hp.host_cmod_cards) == "string" and hp.host_cmod_cards:find("off_better_enemy_balance", 1, true) then
					return true
				end
			end
		end

		return false
	end

	function BL.is_enemy_balance_game()
		if not BL.is_enemy_balance_live() then
			return false
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and type(sm.get_current_state) == "function" and sm:get_current_state()

		if type(st) == "table" and st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			return false
		end

		return true
	end

	-- 回放期只读门控：录像开启了「更好的战备平衡」或「出击槽位拆分」时仅用于回放表现层/HUD，不干扰游戏逻辑
	function BL.is_replaying()
		local np = rawget(_G, "HellBoxNetPlayState")

		return type(np) == "table" and np.active == true
	end

	--------------------------------------------------------------------------
	-- 话题 C：自定义天赋（预埋 8 槽 perk_hb_custom_1..8，动态解析 hb_cperks）
	--------------------------------------------------------------------------
	BL.CUSTOM_ICON_NAMES = {
		"perk_hb_custom_01",
		"perk_hb_custom_02",
		"perk_hb_custom_03",
		"perk_hb_custom_04",
		"perk_hb_custom_05",
		"perk_hb_custom_06",
		"perk_hb_custom_07",
		"perk_hb_custom_08",
	}

	function BL.is_custom_perk_name(name)
		return type(name) == "string" and name:match("^perk_hb_custom_[1-8]$") ~= nil
	end

	local function unesc_token(s)
		return (tostring(s or ""):gsub("%%(%x%x)", function(h)
			return string.char(tonumber(h, 16))
		end))
	end

	function BL.parse_custom_perks(raw)
		local list = {}
		local by_name = {}

		if type(raw) ~= "string" or raw == "" then
			return list, by_name
		end

		for row in raw:gmatch("[^|]+") do
			local parts = {}

			for seg in (row .. "~"):gmatch("([^~]*)~") do
				parts[#parts + 1] = seg
			end

			local slot = tonumber(parts[1])
			local icon_idx = tonumber(parts[2]) or 0

			if slot and slot >= 1 and slot <= 8 and slot == math.floor(slot) then
				local pname = "perk_hb_custom_" .. tostring(slot)
				local icon = BL.CUSTOM_ICON_NAMES[icon_idx + 1] or BL.CUSTOM_ICON_NAMES[1]
				local zh = unesc_token(parts[3] or "")
				local desc = unesc_token(parts[4] or "")
				local aff_raw = parts[5] or ""
				local affixes = {}
				local n_aff = 0

				for kv in aff_raw:gmatch("[^,]+") do
					local ak, av = kv:match("^([%w_]+):(.+)$")

					if ak and av then
						local num = tonumber(av)

						if ak == "knockdown_immune" or ak == "dive_reload" or ak == "dive_invuln"
								or ak == "stealth_cloak" or ak == "start_full_ammo" then
							affixes[ak] = (av == "1" or av == "true")
						else
							affixes[ak] = num ~= nil and num or av
						end

						n_aff = n_aff + 1
					end
				end

				if n_aff > 0 and not by_name[pname] then
					if zh == "" then
						zh = "自定义天赋 " .. tostring(slot)
					end

					local def = {
						slot = slot,
						name = pname,
						icon = icon,
						icon_idx = icon_idx,
						zh = zh,
						desc = desc,
						affixes = affixes,
						_hb_custom = true,
					}

					list[#list + 1] = def
					by_name[pname] = def
				end
			end
		end

		return list, by_name
	end

	local cperk_cache_raw = nil
	local cperk_cache_list = {}
	local cperk_cache_map = {}

	local function raw_custom_perks_str()
		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) ~= "table" or type(cm.param) ~= "function" then
			return ""
		end

		local ok, v = pcall(cm.param, "hb_cperks", "")

		return (ok and type(v) == "string") and v or ""
	end

	function BL.get_custom_perks()
		local raw = raw_custom_perks_str()

		if raw ~= cperk_cache_raw then
			cperk_cache_raw = raw
			cperk_cache_list, cperk_cache_map = BL.parse_custom_perks(raw)
		end

		return cperk_cache_list, cperk_cache_map, raw
	end

	function BL.get_custom_perks_map()
		local _, by_name = BL.get_custom_perks()

		return by_name
	end

	function BL.has_custom_perks_live()
		local list = BL.get_custom_perks()

		return #list > 0
	end

	function BL.has_custom_perks_game()
		if not BL.has_custom_perks_live() then
			return false
		end

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine
		local st = sm and type(sm.get_current_state) == "function" and sm:get_current_state()

		if type(st) == "table" and st.provinggrounds_seed and st.provinggrounds_seed ~= 0 then
			return false
		end

		return true
	end

	function BL.is_any_extra_perk(name)
		return type(name) == "string" and (BL.EXTRA_PERK_MAP[name] ~= nil or BL.is_custom_perk_name(name))
	end

	function BL.get_active_extra_perk_def(name, bal_on, cmap)
		if type(name) ~= "string" then
			return nil
		end

		if bal_on and BL.EXTRA_PERK_MAP[name] then
			return BL.EXTRA_PERK_MAP[name]
		end

		if type(cmap) == "table" and cmap[name] then
			return cmap[name]
		end

		return nil
	end

	function BL.is_balance_replay()
		if not BL.is_replaying() then
			return false
		end

		local np = rawget(_G, "HellBoxNetPlayState")

		if type(np) == "table" and np.replay_bal == true then
			return true
		end

		local cm = rawget(_G, "CustomModifiersMod")

		if type(cm) == "table" and type(cm.replay_param_on) == "function" then
			local ok, on = pcall(cm.replay_param_on, "better_gear_balance")

			if ok and on == true then
				return true
			end
		end

		return false
	end

	function BL.is_split_replay()
		if not BL.is_replaying() then
			return false
		end

		local np = rawget(_G, "HellBoxNetPlayState")

		return type(np) == "table" and np.replay_split == true
	end

	--------------------------------------------------------------------------
	-- 数据定义：剥离的 6 个原版天赋、3 个新天赋、5 个副武器、4 个手雷
	--------------------------------------------------------------------------
	BL.SPLIT_PERKS = {
		perk_revolver_sidearm = true,
		perk_flamepistol_sidearm = true,
		perk_plasmapistol_sidearm = true,
		perk_grenade_incendiary = true,
		perk_grenade_stun = true,
		perk_grenade_smoke = true,
	}

	BL.EXTRA_PERKS = {
		{
			name = "perk_reload_master",
			icon = "perk_reload_master_01",
			zh = "装填大师",
			desc = "出生与呼叫战备武器落地直接满备弹；未拿在手中的个人武器（主/副/支援，不含载具）满5秒自动消耗备弹换满弹（多弹武器需剩余弹量<50%，切回手中重置计时）；背负补给包时，可为所有机甲双臂武器及载具机枪/机炮/HAV主炮按换弹补满（每臂消耗1格补给）。",
		},
		{
			name = "perk_driver_license",
			icon = "perk_driver_license_01",
			zh = "机动车驾驶证",
			desc = "所有载具与机甲战备使用次数×2（如1辆→2辆；并补加冷却防连拍：机甲/装甲车180秒、摩托车90秒）；驾驶载具与机甲时，启动与停止加速度+100%，所有载具移动速度+50%，且所驾驶的载具/机甲受到伤害减免20%。",
		},
		{
			name = "perk_mysterious",
			icon = "perk_mysterious_01",
			zh = "静默协议",
			desc = "脱战8秒后进入烟雾级隐身，进入烟雾弹/烟雾弹幕区域立即进入隐身（每团烟雾限1次）；距敌军碰撞边缘2米内持续3秒才被发现，仅开枪/丢出战备球/扶人/乘载具/受击破隐（消音「忍者」5秒内造伤超3秒破隐）；破隐前1.5秒武器伤害+100%。",
		},
		{
			name = "perk_fortress_core",
			icon = "perk_fortress_core_01",
			zh = "阵地核心",
			desc = "所有有限次数的绿色防御战备使用次数×2（冷却正常）；位于自己已部署绿色战备或进行中的守卫/升旗/保护火箭/保护有血量阵地目标（不含人质护送）30米内时，自身攻/防/移速+5%，对应防御塔伤害/防御/范围+25%（轨道炮炮台额外反重甲，非防御塔绿战备伤害+25%）；不在范围内则自身攻/防/移速-10%，30米外己方防御塔保持原本属性不削减。",
		},
		{
			name = "perk_scavenger",
			icon = "perk_scavenger_01",
			zh = "拾荒者",
			desc = "常规地图初始全属性（伤害/血量/回血速度/换弹速度/防御/战备冷却效率/移速）85%起手，每拾取1个样本+3%伤害/血量/回血/换弹/防御/冷却效率与+1.5%移速（全部无上限，并自动回1格弹药与1颗手雷）；无样本地图（报复打击/首领战/无样本自定义任务图）固定全属性110%与105%移速。",
		},
		{
			name = "perk_orbital_authority",
			icon = "perk_orbital_authority_01",
			zh = "轨道火力权限",
			desc = "所有红色进攻战备伤害+25%，爆炸半径+15%。",
		},
	}

	BL.EXTRA_PERK_MAP = {}

	for _, p in ipairs(BL.EXTRA_PERKS) do
		BL.EXTRA_PERK_MAP[p.name] = p
	end

	-- 增强后的 4 个原版天赋在「更好的战略配备」开启时的说明文本
	BL.ENHANCED_PERK_DESC = {
		perk_lasersight = "激光瞄准线；激光瞄准单位绿色战备优先攻击；仅直射武器生效（对三叉戟不生效）：射程+50%，暴击时先结算护甲减免再对实际伤害增伤（主/副武器+10%、支援战备武器+30%，不改变穿甲破防阈值）。",
		perk_heavy_armor = "重型护甲防护；冲刺移速仅减速8%，免疫击倒效果，受到伤害减免20%。",
		perk_strong_arm = "远投强化；近战伤害+50，受击判定增至2个目标（最多一次打两个）。",
		perk_precision_call_in = "呼叫时间降低50%；有冷却的蓝色战备选1个局内给2个且独立算冷却，但被复制战备的冷却时间延长至125%。",
	}

	BL.SIDEARMS = {
		{
			id = "weapon_pistol",
			zh = "P2和平制造者",
			icon = "wepicon_pistol_01",
			unit_path = "equipment/wep_pistol_01",
			req_perk = nil,
			desc = "标准配发半自动手枪（保留军械库升级）。",
		},
		{
			id = "perk_revolver_sidearm",
			zh = "P6神枪手",
			icon = "perk_pistol_revolver",
			unit_path = "equipment/wep_revolver_01",
			req_perk = "perk_revolver_sidearm",
			desc = "大口径左轮手枪，高威穿甲（需对应手枪DLC）。",
		},
		{
			id = "perk_flamepistol_sidearm",
			zh = "FLAM24烈焰",
			icon = "perk_pistol_flamer",
			unit_path = "equipment/wep_flamepistol_01",
			req_perk = "perk_flamepistol_sidearm",
			desc = "便携式火焰喷射副武器（需对应手枪DLC）。",
		},
		{
			id = "perk_plasmapistol_sidearm",
			zh = "PLAS3焦痕",
			icon = "perk_pistol_plasma",
			unit_path = "equipment/wep_plasmapistol_01",
			req_perk = "perk_plasmapistol_sidearm",
			desc = "等离子爆炸手枪，范围杀伤（需对应手枪DLC）。",
		},
		{
			id = "weapon_saber",
			zh = "军刀",
			icon = "wepicon_saber_01",
			unit_path = "equipment/wep_saber_01",
			req_perk = nil,
			desc = "试炼场礼仪军刀，高伤近战副武器，挥砍可命中范围内所有目标（含友伤，配合有力的臂膀可破首领护甲；携带军刀时所有无刺刀武器含战备武器默认近战瞬切军刀）。",
			desc_vanilla = "试炼场礼仪军刀（原版属性），近战副武器。",
		},
	}

	BL.SIDEARM_MAP = {}
	BL.SPLIT_SIDEARMS = {}

	for _, s in ipairs(BL.SIDEARMS) do
		BL.SIDEARM_MAP[s.id] = s
		BL.SPLIT_SIDEARMS[#BL.SPLIT_SIDEARMS + 1] = s
	end

	local function visible_sidearms(_bal_on)
		return BL.SIDEARMS
	end

	BL.GRENADES = {
		{
			id = "grenade_frag",
			zh = "破片手雷",
			icon = "perk_grenade_frag_01",
			unit_path = "equipment/equipment_grenade_01",
			req_perk = nil,
			desc = "标准高爆破片手雷，兼具反步兵与拆巢能力。",
		},
		{
			id = "perk_grenade_incendiary",
			zh = "燃烧弹",
			icon = "perk_grenade_incendiary_01",
			unit_path = "equipment/equipment_grenade_incendiary",
			req_perk = "perk_grenade_incendiary",
			desc = "爆炸后留下一片持续火墙封锁路线。",
		},
		{
			id = "perk_grenade_stun",
			zh = "晕眩弹",
			icon = "perk_grenade_stun_01",
			unit_path = "equipment/equipment_grenade_stun",
			req_perk = "perk_grenade_stun",
			desc = "大范围震荡致晕敌人，便于脱身或集火。",
		},
		{
			id = "perk_grenade_smoke",
			zh = "烟雾弹",
			icon = "perk_grenade_smoke_01",
			unit_path = "equipment/equipment_grenade_smoke",
			req_perk = "perk_grenade_smoke",
			desc = "制造隐身烟幕，处于烟雾范围内敌人将无法侦测与索敌。",
		},
	}

	BL.GRENADE_MAP = {}

	for _, g in ipairs(BL.GRENADES) do
		BL.GRENADE_MAP[g.id] = g
	end

	-- 安全兜底的原版合法天赋名（原版存档绝不能写入新天赋名，否则关 Mod 崩档）
	local SAFE_VANILLA_PERK = "perk_lasersight"

	--------------------------------------------------------------------------
	-- 本地预设存取：%APPDATA%/Arrowhead/Helldivers/hellbox/better-loadout.txt
	-- 格式：key = "<pad>_<fav>" -> { perk = ..., sidearm = ..., grenade = ... }
	--------------------------------------------------------------------------
	BL.prefs = BL.prefs or {}       -- ["pad_fav"] = { perk=..., sidearm=..., grenade=... }
	BL.active_sel = BL.active_sel or {} -- [pad_number] = { perk=..., sidearm=..., grenade=... }（本局实际生效）
	BL.drawn_extra = BL.drawn_extra or {} -- [pad_number] = { sidearm=..., grenade=... }（房主随机抽取结果）
	BL.prefs_loaded = BL.prefs_loaded or false

	local function pref_key(pad, fav)
		return tostring(pad or 1) .. "_" .. tostring(fav or 1)
	end

	local function load_prefs()
		if BL.prefs_loaded then
			return
		end

		BL.prefs_loaded = true

		local d = hb_dir()
		local f = d and io.open(d .. "better-loadout.txt", "rb")

		if not f then
			return
		end

		local text = f:read("*a") or ""

		f:close()

		if not text:match("^HBBL1") then
			return
		end

		for line in text:gmatch("[^\r\n]+") do
			local pk, perk, side, gren = line:match("^([%d_]+)=([^|]*)|([^|]*)|([^|]*)$")

			if pk then
				local saved_perk = (perk ~= "") and perk or nil

				BL.prefs[pk] = {
					perk = saved_perk,
					sidearm = BL.SIDEARM_MAP[side] and side or "weapon_pistol",
					grenade = BL.GRENADE_MAP[gren] and gren or "grenade_frag",
				}
			end
		end
	end

	local function save_prefs()
		local d = hb_dir()

		if not d then
			return
		end

		local lines = { "HBBL1" }
		local keys = {}

		for k in pairs(BL.prefs) do
			keys[#keys + 1] = k
		end

		table.sort(keys)

		for _, k in ipairs(keys) do
			local v = BL.prefs[k]

			if type(v) == "table" then
				lines[#lines + 1] = string.format("%s=%s|%s|%s", k, v.perk or "", v.sidearm or "weapon_pistol", v.grenade or "grenade_frag")
			end
		end

		local tmp = d .. "better-loadout.txt.tmp"
		local dst = d .. "better-loadout.txt"
		local f = io.open(tmp, "wb")

		if not f then
			return
		end

		f:write(table.concat(lines, "\n") .. "\n")
		f:close()

		if not os.rename(tmp, dst) then
			os.remove(dst)
			os.rename(tmp, dst)
		end
	end

	local function get_pref(pad, fav)
		load_prefs()

		local k = pref_key(pad, fav)
		local v = BL.prefs[k]

		if not v then
			v = { perk = nil, sidearm = "weapon_pistol", grenade = "grenade_frag" }
			BL.prefs[k] = v
		end

		return v
	end

	--------------------------------------------------------------------------
	-- 严格 DLC & 解锁检测（兼容「经验冻结」放行按等级解锁的非 DLC 物品，绝不绕过付费 DLC）
	--------------------------------------------------------------------------
	local function xp_freeze_on()
		local cfg = rawget(_G, "HellBoxOptions")

		return type(cfg) == "table" and cfg.xp_freeze == true
	end

	local function has_perk_unlocked(pad, req_perk, orig_unlocked_set)
		if not req_perk then
			return true
		end

		-- 0) 游戏原生 available_items.perks 已经由官方引擎做过完整 DLC + 等级校验，在名单内直接放行
		if type(orig_unlocked_set) == "table" and orig_unlocked_set[req_perk] == true then
			return true
		end

		-- 1) 付费 DLC 严格校验（真实签名：UserManager:get_user_id(pad) — PC 键鼠 pad=0，不可减 1！）
		local dlc = rawget(_G, "DlcSettings")
		local is_dlc = false

		if type(dlc) == "table" and type(dlc.is_item_dlc) == "function" then
			local ok_d, flag = pcall(dlc.is_item_dlc, req_perk)

			if ok_d and flag then
				is_dlc = true

				local um = rawget(_G, "UserManager")
				local ok_u, uid = pcall(function()
					if type(um) ~= "table" then
						return nil
					end

					local id = pad ~= nil and um:get_user_id(pad) or nil

					if id == nil then
						id = um:get_user_id()
					end

					if id == nil then
						id = um:get_user_id(0)
					end

					return id
				end)
				local ok_e, ents = pcall(function()
					return ok_u and uid ~= nil and dlc.get_combined_entitlements(uid) or nil
				end)

				if ok_e and ents ~= nil and type(dlc.can_use) == "function" then
					local ok_c, can = pcall(dlc.can_use, req_perk, ents)

					if ok_c then
						return can == true
					end
				end

				-- 兜底走 ProfileToolMod.item_on（同样先查 DLC）
				local pt = rawget(_G, "ProfileToolMod")

				if type(pt) == "table" and type(pt.item_on) == "function" then
					local ok_p, yes = pcall(pt.item_on, "perks", req_perk)

					if ok_p and yes ~= nil then
						return yes == true
					end
				end

				return false
			end
		end

		-- 2) 非 DLC 的按等级解锁物品：开启「经验冻结」时直接放行
		if not is_dlc and xp_freeze_on() then
			return true
		end

		-- 3) 兜底查 ProfileToolMod.item_on
		local pt = rawget(_G, "ProfileToolMod")

		if type(pt) == "table" and type(pt.item_on) == "function" then
			local ok, yes = pcall(pt.item_on, "perks", req_perk)

			if ok and yes ~= nil then
				return yes == true
			end
		end

		return false
	end

	BL.has_perk_unlocked = has_perk_unlocked

	--------------------------------------------------------------------------
	-- 本地化字符串 Hook（支持缺字安全回退）
	--------------------------------------------------------------------------
	local LOC_TEXT = {
		loadout_sidearm_title = "副武器",
		loadout_grenade_title = "手雷",
		grenade_frag = "破片手雷",
		grenade_frag_d = "标准高爆破片手雷，兼具反步兵与拆巢能力。",
		weapon_saber = "军刀",
		weapon_saber_d = "试炼场礼仪军刀，强力近战副武器。",
	}

	for _, p in ipairs(BL.EXTRA_PERKS) do
		LOC_TEXT[p.name] = p.zh
		LOC_TEXT[p.name .. "_d"] = p.desc
	end

	for _, s in ipairs(BL.SIDEARMS) do
		LOC_TEXT["hb_bl_name_" .. s.id] = s.zh
		LOC_TEXT["hb_bl_desc_" .. s.id] = s.desc
		LOC_TEXT["hb_bl_desc_locked_" .. s.id] = s.desc .. "\n（需解锁或拥有对应 DLC）"
	end

	for _, g in ipairs(BL.GRENADES) do
		LOC_TEXT["hb_bl_name_" .. g.id] = g.zh
		LOC_TEXT["hb_bl_desc_" .. g.id] = g.desc
		LOC_TEXT["hb_bl_desc_locked_" .. g.id] = g.desc .. "\n（需解锁或拥有对应 DLC）"
	end

	local function hook_localization()
		local lm = rawget(_G, "LocalizationManager")

		if type(lm) ~= "table" or type(lm.string) ~= "function" or rawget(lm, "_hb_bl_loc") then
			return
		end

		local orig = lm.string

		lm.string = function(self, key, ...)
			if type(key) == "string" then
				local bal_on = BL.is_balance_live() or BL.is_balance_game()
				local cmap = BL.get_custom_perks_map()

				if cmap[key] then
					return cmap[key].zh
				end

				local cbase = key:match("^(perk_hb_custom_[1-8])_d$")

				if cbase and cmap[cbase] then
					return cmap[cbase].desc ~= "" and cmap[cbase].desc or cmap[cbase].zh
				end

				if not bal_on and key == "hb_bl_desc_weapon_saber" then
					local sdef = BL.SIDEARM_MAP.weapon_saber
					if sdef and sdef.desc_vanilla then
						return sdef.desc_vanilla
					end
				end

				if LOC_TEXT[key] and (bal_on or (key ~= "weapon_saber" and key ~= "weapon_saber_d")) then
					return LOC_TEXT[key]
				end

				if bal_on then
					local base = key:match("^(.+)_d$")

					if base and BL.ENHANCED_PERK_DESC[base] then
						return BL.ENHANCED_PERK_DESC[base]
					end
				end
			end

			return orig(self, key, ...)
		end
		lm._hb_bl_loc = true
	end

	-- 画中文时防原版精简字体缺字：直接借用 chat 字体（含完整 38915 汉字）画自定义短词
	local function draw_zh_text(gui, text, pos, color, font_fallback)
		if type(gui) ~= "table" or type(text) ~= "string" then
			return
		end

		-- 若包含非 ASCII 且 chat 字体存在，使用 chat 字体避免方块乱码
		local has_zh = text:find("[\128-\255]") ~= nil
		local prev_font = gui.current_font

		if has_zh and type(gui.fonts) == "table" and gui.fonts.chat then
			gui:set_current_font("chat")
		elseif font_fallback then
			gui:set_current_font(font_fallback)
		end

		pcall(gui.text, gui, text, pos, color)

		if prev_font and gui.current_font ~= prev_font then
			gui.current_font = prev_font
		end
	end

	--------------------------------------------------------------------------
	-- 房主配装联动辅助
	--------------------------------------------------------------------------
	local function host_rule_val(kind, id)
		local hl = rawget(_G, "HellBoxHostLoadout")

		if type(hl) == "table" and type(hl.slot_value) == "function" then
			return hl.slot_value(kind, id)
		end

		return nil
	end

	local function slot_is_random(m, kind, id)
		local v = host_rule_val(kind, id)

		if v == "?" then
			return true
		elseif v ~= nil then
			return false
		end

		return m and m.random_loadout == true
	end

	local function slot_is_locked(kind, id)
		local v = host_rule_val(kind, id)

		return v ~= nil and v ~= "?"
	end

	--------------------------------------------------------------------------
	-- 选装备界面状态初始化与天赋池过滤
	--------------------------------------------------------------------------
	local function make_extra_perk_item(def)
		return {
			name = def.name,
			icon = def.icon,
			description = def.name .. "_d",
			_hb_extra = true,
		}
	end

	local function ensure_menu_state(self, m, pad)
		if type(m) ~= "table" then
			return nil
		end

		local split_on = BL.is_split_live()
		local bal_on = BL.is_balance_live()
		local _, cmap, cperk_sig = BL.get_custom_perks()
		local cperk_on = cperk_sig ~= "" and next(cmap) ~= nil
		local st = m.hb_bl

		if not st then
			st = {
				pad = pad or 1,
				orig_unlocked = {},
				focus = nil,       -- nil | "sidearm" | "grenade"
				hover = nil,       -- nil | "sidearm" | "grenade"
				sub = nil,         -- nil | "sidearm" | "grenade"
				sub_idx = 1,
				sub_hover = nil,
				custom_perk = nil,
				sidearm = "weapon_pistol",
				grenade = "grenade_frag",
				last_fav = nil,
				last_bal = nil,
				last_cperk_sig = nil,
			}

			-- 趁原生 available_items 还未被过滤，先完整记录游戏判定的已解锁原版天赋清单（含 DLC 校验结果）
			local avp = m.available_items and m.available_items.perks

			if type(avp) == "table" and type(avp.groups) == "table" then
				for _, g in ipairs(avp.groups) do
					for _, it in ipairs(type(g) == "table" and g.items or {}) do
						if type(it) == "table" and it.name then
							st.orig_unlocked[it.name] = true
						end
					end
				end

				-- 备份原版天赋分组，关闭修正参数时还原
				st.orig_perk_groups = avp.groups
			end

			m.hb_bl = st
		end

		st.pad = pad or st.pad or 1

		-- 切换预设 1/2/3、平衡开关或自定义天赋定义变化时重新加载对应的本地偏好
		local fav = m.loadout_index or 1

		if st.last_fav ~= fav or st.last_bal ~= bal_on or st.last_cperk_sig ~= cperk_sig then
			st.last_fav = fav
			st.last_bal = bal_on
			st.last_cperk_sig = cperk_sig

			local pref = get_pref(st.pad, fav)

			st.sidearm = BL.SIDEARM_MAP[pref.sidearm] and pref.sidearm or "weapon_pistol"
			st.grenade = BL.GRENADE_MAP[pref.grenade] and pref.grenade or "grenade_frag"
			local pref_def = BL.get_active_extra_perk_def(pref.perk, bal_on, cmap)
			st.custom_perk = pref_def and pref.perk or nil

			-- 若开启分槽且原版预设中原本装着被剥离的手枪/手雷天赋，自动迁移到副武器/手雷槽，天赋切回安全默认值
			local cur_perk_item = m.loadout_menu and m.loadout_menu[1] and m.loadout_menu[1].item
			local cur_perk_name = type(cur_perk_item) == "table" and cur_perk_item.name or nil

			if split_on and cur_perk_name and BL.SPLIT_PERKS[cur_perk_name] then
				if BL.SIDEARM_MAP[cur_perk_name] and pref.sidearm == "weapon_pistol" then
					st.sidearm = cur_perk_name
				elseif BL.GRENADE_MAP[cur_perk_name] and pref.grenade == "grenade_frag" then
					st.grenade = cur_perk_name
				end

				local ok, fallback = pcall(LoadoutSettings.get_item, "perks", SAFE_VANILLA_PERK)

				if ok and type(fallback) == "table" then
					m.loadout_menu[1].item = table.clone(fallback)
				end
			end

			-- 如果平衡或自定义天赋开启且该预设记录了有效额外天赋，回显到天赋格；否则净化失效的额外天赋格
			if pref_def and m.loadout_menu and m.loadout_menu[1] then
				m.loadout_menu[1].item = make_extra_perk_item(pref_def)
			else
				local slot1 = m.loadout_menu and m.loadout_menu[1]
				local it1 = type(slot1) == "table" and slot1.item
				local pn1 = type(it1) == "table" and it1.name or nil

				if pn1 and BL.is_any_extra_perk(pn1) and not BL.get_active_extra_perk_def(pn1, bal_on, cmap) then
					local ok, fallback = pcall(LoadoutSettings.get_item, "perks", SAFE_VANILLA_PERK)

					if ok and type(fallback) == "table" then
						slot1.item = table.clone(fallback)
					end
				end
			end
		end

		if st.custom_perk and not BL.get_active_extra_perk_def(st.custom_perk, bal_on, cmap) then
			st.custom_perk = nil
		end

		if not split_on and not bal_on then
			if st.sidearm == "weapon_saber" then
				st.sidearm = "weapon_pistol"
			end
		end

		-- DLC / 解锁二次复核（防止改存档或退订 DLC 后残留）
		local sdef = BL.SIDEARM_MAP[st.sidearm]

		if not sdef or not has_perk_unlocked(st.pad, sdef.req_perk, st.orig_unlocked) then
			st.sidearm = "weapon_pistol"
		end

		local gdef = BL.GRENADE_MAP[st.grenade]

		if not gdef or not has_perk_unlocked(st.pad, gdef.req_perk, st.orig_unlocked) then
			st.grenade = "grenade_frag"
		end

		-- 应用房主定配装锁定（副武器 / 手雷 / 新天赋）
		local lock_s = host_rule_val("sidearm")

		if lock_s and lock_s ~= "?" and BL.SIDEARM_MAP[lock_s] and (split_on or bal_on or lock_s ~= "weapon_saber") then
			st.shown_sidearm = lock_s
		else
			st.shown_sidearm = st.sidearm
		end

		local lock_g = host_rule_val("grenade")

		if lock_g and lock_g ~= "?" and BL.GRENADE_MAP[lock_g] then
			st.shown_grenade = lock_g
		else
			st.shown_grenade = st.grenade
		end

		local lock_p = host_rule_val("perks")
		local lock_def = lock_p and BL.get_active_extra_perk_def(lock_p, bal_on, cmap) or nil

		if lock_def and m.loadout_menu and m.loadout_menu[1] then
			m.loadout_menu[1].item = make_extra_perk_item(lock_def)
			st.shown_extra_perk = lock_p
		else
			st.shown_extra_perk = nil
		end

		return st
	end

	-- 过滤天赋子菜单：split_on 剥离 6 个手枪/手雷天赋；bal_on 追加 6 个平衡新天赋；cperk_on 动态追加自定义天赋
	local function apply_perk_filter(m, st, split_on, bal_on, cperks_list, cperk_sig)
		local avp = type(m) == "table" and m.available_items and m.available_items.perks

		if type(avp) ~= "table" or not st or not st.orig_perk_groups then
			return
		end

		if bal_on == nil then
			bal_on = split_on and BL.is_balance_live() or false
		end

		if cperks_list == nil then
			local clist, _, csig = BL.get_custom_perks()
			cperks_list = clist
			cperk_sig = csig
		end

		local cperk_on = type(cperks_list) == "table" and #cperks_list > 0

		if not split_on and not bal_on and not cperk_on then
			avp.groups = st.orig_perk_groups
			st.filtered_perk_groups = st.orig_perk_groups

			return
		end

		st.perk_groups_cache = st.perk_groups_cache or {}

		local mode_key = (split_on and "S" or "_") .. (bal_on and "B" or "_") .. "|" .. tostring(cperk_on and (cperk_sig or "") or "")
		local cached = st.perk_groups_cache[mode_key]

		if not cached then
			local out_groups = {}

			for _, g in ipairs(st.orig_perk_groups) do
				if type(g) == "table" and type(g.items) == "table" then
					local kept = {}

					for _, it in ipairs(g.items) do
						if type(it) == "table" and (not split_on or not BL.SPLIT_PERKS[it.name]) then
							kept[#kept + 1] = it
						end
					end

					if #kept > 0 then
						local ng = {}

						for k, v in pairs(g) do
							ng[k] = v
						end

						ng.items = kept
						out_groups[#out_groups + 1] = ng
					end
				end
			end

			-- 仅开启「更好的战备平衡」时追加 6 个平衡向新天赋（每行独立 group）
			if bal_on then
				for _, def in ipairs(BL.EXTRA_PERKS) do
					out_groups[#out_groups + 1] = {
						item_index = 1,
						name = def.name,
						items = {
							make_extra_perk_item(def),
						},
					}
				end
			end

			-- 话题 C：当前房间分享码定义了自定义天赋时，按定义动态显现（未定义槽位完全隐藏）
			if cperk_on then
				for _, def in ipairs(cperks_list) do
					out_groups[#out_groups + 1] = {
						item_index = 1,
						name = def.name,
						items = {
							make_extra_perk_item(def),
						},
					}
				end
			end

			cached = out_groups
			st.perk_groups_cache[mode_key] = cached
		end

		st.filtered_perk_groups = cached
		avp.groups = cached
	end

	-- 将选装备界面的自定义天赋格（含 host_loadout 暂存的 hb_orig）净化为原版合法占位天赋
	local function sanitize_extra_perk_slot(m)
		local slot = type(m) == "table" and m.loadout_menu and m.loadout_menu[1]

		if type(slot) ~= "table" then
			return
		end

		local item1 = slot.item
		local pname = type(item1) == "table" and item1.name or nil
		local orig1 = slot.hb_orig
		local oname = type(orig1) == "table" and orig1.name or nil

		if (pname and BL.is_any_extra_perk(pname)) or (oname and BL.is_any_extra_perk(oname)) then
			local ok, fallback = pcall(LoadoutSettings.get_item, "perks", SAFE_VANILLA_PERK)

			if ok and type(fallback) == "table" then
				if pname and BL.is_any_extra_perk(pname) then
					slot.item = table.clone(fallback)
				end

				if oname and BL.is_any_extra_perk(oname) then
					slot.hb_orig = table.clone(fallback)
				end
			end
		end
	end

	-- 构造仅包含合法原版天赋的分组（供 o_exit 期间临时限制原版 / host_loadout 的随机池）
	local function build_vanilla_perk_groups(st, cur_groups, split_on)
		local src = (type(st) == "table" and type(st.orig_perk_groups) == "table") and st.orig_perk_groups or cur_groups

		if type(src) ~= "table" then
			return cur_groups
		end

		if split_on == nil then
			split_on = BL.is_split_live()
		end

		local out_nosplit = {}
		local out_all_vanilla = {}

		for _, g in ipairs(src) do
			if type(g) == "table" and type(g.items) == "table" then
				local kept_nosplit = {}
				local kept_vanilla = {}

				for _, it in ipairs(g.items) do
					if type(it) == "table" and type(it.name) == "string" and not BL.EXTRA_PERK_MAP[it.name] then
						kept_vanilla[#kept_vanilla + 1] = it

						if not BL.SPLIT_PERKS[it.name] then
							kept_nosplit[#kept_nosplit + 1] = it
						end
					end
				end

				if #kept_nosplit > 0 then
					local ng = {}

					for k, v in pairs(g) do
						ng[k] = v
					end

					ng.items = kept_nosplit
					out_nosplit[#out_nosplit + 1] = ng
				end

				if #kept_vanilla > 0 then
					local ng = {}

					for k, v in pairs(g) do
						ng[k] = v
					end

					ng.items = kept_vanilla
					out_all_vanilla[#out_all_vanilla + 1] = ng
				end
			end
		end

		if split_on and #out_nosplit > 0 then
			return out_nosplit
		end

		if #out_all_vanilla > 0 then
			return out_all_vanilla
		end

		return src
	end

	-- 切预设或离开选装备界面前：把真实选择记入本地偏好，并确保原版格子里不留新天赋对象（防原版存盘崩）
	local function snapshot_and_sanitize_menu(m)
		local st = type(m) == "table" and m.hb_bl

		if not st then
			sanitize_extra_perk_slot(m)

			return
		end

		local bal_on = BL.is_balance_live()
		local split_on = BL.is_split_live()
		local _, cmap = BL.get_custom_perks()
		local cperk_on = next(cmap) ~= nil
		local item1 = m.loadout_menu and m.loadout_menu[1] and m.loadout_menu[1].item
		local pname = type(item1) == "table" and item1.name or nil
		local lock_p = host_rule_val("perks")
		local perk_locked = (lock_p ~= nil and lock_p ~= "?")

		if not perk_locked and not m.random_loadout then
			if pname and BL.get_active_extra_perk_def(pname, bal_on, cmap) then
				st.custom_perk = pname
			elseif pname and (not split_on or not BL.SPLIT_PERKS[pname]) then
				st.custom_perk = nil
			end
		end

		local fav = m.loadout_index or st.last_fav or 1

		if fav >= 1 and fav <= 3 then
			local pref = get_pref(st.pad, fav)

			if (bal_on or cperk_on) and not perk_locked then
				pref.perk = st.custom_perk
			end

			if split_on then
				pref.sidearm = st.sidearm
				pref.grenade = st.grenade
			end

			save_prefs()
		end

		-- 记录本机手柄的实际选择（供出生发装 & better_perks 使用）
		local eff_custom = (bal_on or cperk_on) and (st.shown_extra_perk or st.custom_perk) or nil
		local eff_lock_p = (perk_locked and (bal_on or not BL.EXTRA_PERK_MAP[lock_p])) and lock_p or nil
		local eff_pname = (pname and (bal_on or not BL.EXTRA_PERK_MAP[pname])) and pname or nil
		local final_perk = eff_lock_p or eff_custom or eff_pname or SAFE_VANILLA_PERK
		local eff_sidearm = st.shown_sidearm or st.sidearm or "weapon_pistol"

		if not split_on and not bal_on and eff_sidearm == "weapon_saber" then
			eff_sidearm = "weapon_pistol"
		end

		BL.active_sel[st.pad] = {
			perk = final_perk,
			sidearm = eff_sidearm,
			grenade = st.shown_grenade or st.grenade or "grenade_frag",
		}

		-- 净化原版格子：若为新天赋则暂替为合法原版天赋，保证 SaveManager 写档 100% 安全
		sanitize_extra_perk_slot(m)
	end

	-- o_exit 后将本次统一抽取的天赋同步到 SaveManager.random_loadout 与 HellBoxHostLoadout.draws，确保三处同源
	local function sync_drawn_perks_after_exit(self)
		local players = self.parent and self.parent.players

		if type(players) ~= "table" or type(self.option_menus) ~= "table" then
			return
		end

		local hl = rawget(_G, "HellBoxHostLoadout")
		local sm = rawget(_G, "SaveManager")
		local gs = rawget(_G, "GameSettings")
		local um = rawget(_G, "UserManager")

		for i, m in ipairs(self.option_menus) do
			local pl = players[i]
			local pad = type(pl) == "table" and pl.pad_number

			if pad ~= nil and pl.player_go and pl.player_go:owned() then
				local drawn = BL.drawn_extra[pad]
				local picked = type(drawn) == "table" and drawn.perk or nil

				if type(picked) == "string" and picked ~= "" then
					local vanilla_perk = BL.EXTRA_PERK_MAP[picked] and SAFE_VANILLA_PERK or picked

					if type(hl) == "table" and type(hl.draws) == "table" and type(hl.draws[pad]) == "table"
							and hl.draws[pad].perk ~= nil then
						hl.draws[pad].perk = vanilla_perk
					end

					local ok_u, using_rnd = pcall(pl.player_go.get, pl.player_go, "using_random_loadout")

					if ok_u and using_rnd and type(sm) == "table" then
						local is_main = rawget(_G, "IS_PS4")
							or (type(gs) == "table" and type(gs.get_main_pad_number) == "function" and pad == gs.get_main_pad_number())

						if is_main and type(um) == "table" and type(um.get_user_id) == "function" then
							local ok_id, uid = pcall(um.get_user_id, um, pad)

							if ok_id and uid ~= nil then
								local ok_rl, rl = pcall(sm.user_get, sm, "random_loadout", uid)

								if ok_rl and type(rl) == "table" then
									rl.perk = vanilla_perk
									pcall(sm.user_set, sm, "random_loadout", rl, uid)
								end
							end
						else
							local rkey = "random_loadout_" .. tostring(pad)
							local ok_rl, rl = pcall(sm.get, sm, rkey)

							if ok_rl and type(rl) == "table" then
								rl.perk = vanilla_perk
								pcall(sm.set, sm, rkey, rl)
							end
						end
					end
				end
			end
		end
	end

	-- 随机抽取副武器 / 手雷 / 天赋（遵循 DLC 解锁限制与分槽/平衡门控）
	local function draw_random_extras(self)
		local split_on = BL.is_split_live()
		local bal_on = BL.is_balance_live()
		local cperk_on = BL.has_custom_perks_live()

		if (not split_on and not bal_on and not cperk_on) or self.is_proving_ground_trial or type(self.option_menus) ~= "table" then
			return
		end

		local players = self.parent and self.parent.players
		local side_list = visible_sidearms(bal_on)

		for i, m in ipairs(self.option_menus) do
			local pl = type(players) == "table" and players[i]
			local pad = type(pl) == "table" and pl.pad_number

			if pad and pl.player_go and pl.player_go:owned() and type(m) == "table" and m.hb_bl then
				local st = m.hb_bl
				local drawn = {}

				if split_on and slot_is_random(m, "sidearm") then
					local pool = {}

					for _, s in ipairs(side_list) do
						if has_perk_unlocked(pad, s.req_perk, st.orig_unlocked) then
							pool[#pool + 1] = s.id
						end
					end

					if #pool > 0 then
						drawn.sidearm = pool[math.random(#pool)]
					end
				end

				if split_on and slot_is_random(m, "grenade") then
					local pool = {}

					for _, g in ipairs(BL.GRENADES) do
						if has_perk_unlocked(pad, g.req_perk, st.orig_unlocked) then
							pool[#pool + 1] = g.id
						end
					end

					if #pool > 0 then
						drawn.grenade = pool[math.random(#pool)]
					end
				end

				-- 整套随机或房主随机天赋时，从当前模式下允许的天赋池抽取
				if slot_is_random(m, "perks") then
					local pool = {}

					for _, g in ipairs(st.filtered_perk_groups or {}) do
						for _, it in ipairs(g.items or {}) do
							if it.name then
								pool[#pool + 1] = it.name
							end
						end
					end

					if #pool > 0 then
						drawn.perk = pool[math.random(#pool)]
					end
				end

				BL.drawn_extra[pad] = drawn
			end
		end
	end

	--------------------------------------------------------------------------
	-- 绘制自定义子菜单（副武器 / 手雷列表，复刻原版选择天赋 draw_perks 画面）
	--------------------------------------------------------------------------
	local function draw_fit_icon(self, gui, icon, box_x, box_y, box_w, box_h, z, tint)
		if type(icon) ~= "string" then
			return
		end

		local is_wep = icon:sub(1, 8) == "wepicon_"
		local ref = is_wep and self.primary_weapon_icon_size or self.perk_icon_size
		local rw = (type(ref) == "table" and tonumber(ref[1])) or (is_wep and 180 or 240)
		local rh = (type(ref) == "table" and tonumber(ref[2])) or 60
		local scale = math.min((box_w - 8) / rw, (box_h - 8) / rh)

		if scale > 1 then
			scale = 1
		end

		local iw = rw * scale
		local ih = rh * scale
		local ix = box_x + (box_w - iw) * 0.5
		local iy = box_y + (box_h - ih) * 0.5

		pcall(gui.image, gui, icon, Vector3(ix, iy, z), Vector2(iw, ih), tint)
	end

	local function draw_custom_submenu(self, dt, gui, hd_gui_s, w, h, z, m, pad)
		local st = m.hb_bl
		local is_side = st.sub == "sidearm"
		local list = is_side and visible_sidearms(BL.is_balance_live()) or BL.GRENADES
		local title = is_side and LocalizationManager:string("loadout_sidearm_title") or LocalizationManager:string("loadout_grenade_title")
		local cur_id = is_side and st.sidearm or st.grenade
		local n = #list
		local max_scroll = math.max(1, n - 2)

		local list_pos = Vector2(0, 200)
		local list_sz = Vector2(w, 220)

		gui:set_clip_region({ list_pos.x, list_pos.y, list_sz.x, list_sz.y })

		local perk_sz = Vector2(unpack(self.perk_icon_size))

		gui:set_current_font("body_large")
		gui:text(title, Vector3(10, h - 34, z), Color(255, 200, 200, 200))

		local step = perk_sz.y + 10
		local scroll_idx = st.sub_idx - 1

		if pad == _G.KEYBOARD_MOUSE_PAD_NUMBER then
			if m.y_scroll_input_mouse and (self.force_scroll_items or MenuScreenBase.is_box_selected_by_cursor(self, gui, list_pos, list_sz, pad)) then
				st.sub_scroll = math.clamp((st.sub_scroll or 1) + m.y_scroll_input_mouse, 1, max_scroll)
				m.y_scroll_input_mouse = nil
			end

			scroll_idx = st.sub_scroll or 1
		end

		local vis_start = math.clamp(scroll_idx, 1, max_scroll)
		local cur_y = h - 160 + math.max(step * math.min(vis_start, n), step)

		st.sub_hover = nil

		local active_item = list[st.sub_idx] or list[1]
		local hover_item = nil
		local blink = self.parent and self.parent.selection_blink or 0

		for idx, item in ipairs(list) do
			local visible = (vis_start <= idx and idx <= vis_start + 2)
			local is_sel = (idx == st.sub_idx)

			if is_sel then
				active_item = item
			end

			if visible then
				local box_x = 10
				local box_y = cur_y - perk_sz.y * 0.5
				local box_pos = Vector3(box_x, box_y, z)
				local box_sz = Vector2(w - 20, 60)
				local unlocked = has_perk_unlocked(pad, item.req_perk, st.orig_unlocked)
				local is_eq = (item.id == cur_id)
				local tint = unlocked and Color(255, 255, 255, 255) or Color(90, 140, 140, 140)

				if item.icon:sub(1, 8) == "wepicon_" then
					draw_fit_icon(self, gui, item.icon, box_x, box_y, box_sz.x, box_sz.y, z, tint)
				else
					pcall(gui.image, gui, item.icon, Vector3(6, box_y, z), perk_sz, tint)
				end

				if not unlocked then
					gui:image("icon_lock_small", Vector3(w - 30, box_y + box_sz.y - 22, z + 2), Vector2(18, 18), Color(235, 255, 255, 255))
				elseif is_eq then
					gui:rect(Vector3(box_x + 2, box_y + 4, z + 2), Vector2(3, box_sz.y - 8), Color(220, 245, 200, 75))
				end

				if is_sel then
					gui:image("selectionbox_01", box_pos, box_sz, Color(200 - 80 * blink, 255, 255, 255))
					gui:rect(box_pos + Vector3(0, 0, 100), box_sz, Color(200 * (m.confirm_selection_blink or 0), 200, 200, 200))
				end

				if m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, box_pos, box_sz, pad) then
					hover_item = item
					st.sub_hover = idx

					if self.cursor_moved and st.sub_idx ~= idx then
						st.sub_idx = idx
						self:reset_description_scroll(m)
						pcall(self.play_sound_scroll, self, nil, pad)
					end

					if not is_sel then
						gui:image("selectionbox_mouseover_01", box_pos, box_sz, Color(100 - 40 * blink, 255, 255, 255))
					end
				end

				gui:image("listbox_01", Vector3(box_x, box_y, z - 1), box_sz, Color(120, 255, 255, 255))
			end

			cur_y = cur_y - step
		end

		local desc_item = hover_item or active_item

		if desc_item then
			local unlocked = has_perk_unlocked(pad, desc_item.req_perk, st.orig_unlocked)
			local name_key = "hb_bl_name_" .. desc_item.id
			local desc_key = (unlocked and "hb_bl_desc_" or "hb_bl_desc_locked_") .. desc_item.id

			pcall(self.draw_description, self, dt, gui, hd_gui_s, w, h, z, name_key, desc_key, nil, nil, nil, nil, m, nil, pad)
		end

		local can_scroll = n > 3

		pcall(self.draw_arrows, self, gui, w, h, z, can_scroll and vis_start > 1, can_scroll and vis_start < max_scroll, -4, pad, st.sub_hover ~= nil)
	end

	--------------------------------------------------------------------------
	-- Steam 成员数据实时同步（选装备界面 + 局内：同步真实天赋 / 副武器 / 手雷给队友）
	--------------------------------------------------------------------------
	local last_pub_perk
	local last_pub_bl
	local last_pub_lobby

	local function check_pub_lobby(lobby_handle)
		if lobby_handle ~= last_pub_lobby then
			last_pub_lobby = lobby_handle
			last_pub_perk = nil
			last_pub_bl = nil
		end
	end

	local function sync_member_perk(perk_name)
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or not lobby.lobby or lobby.backend_type ~= "STEAM" then
			last_pub_lobby = nil
			last_pub_perk = nil
			last_pub_bl = nil

			return
		end

		check_pub_lobby(lobby.lobby)

		local sl = rawget(_G, "SteamLobby")

		if type(sl) ~= "table" or type(sl.set_member_data) ~= "function" then
			return
		end

		local any_on = BL.is_split_game() or BL.is_split_live() or BL.is_balance_game() or BL.is_balance_live()
			or BL.has_custom_perks_live() or BL.has_custom_perks_game()
		local val = (any_on and perk_name) or ""

		if val ~= last_pub_perk then
			pcall(sl.set_member_data, lobby.lobby, "hb_perk", val)
			last_pub_perk = val
		end
	end

	local function sync_member_bl(val)
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby

		if type(lobby) ~= "table" or not lobby.lobby or lobby.backend_type ~= "STEAM" then
			last_pub_lobby = nil
			last_pub_perk = nil
			last_pub_bl = nil

			return
		end

		check_pub_lobby(lobby.lobby)

		local sl = rawget(_G, "SteamLobby")

		if type(sl) ~= "table" or type(sl.set_member_data) ~= "function" then
			return
		end

		local any_on = BL.is_split_live() or BL.is_split_game() or BL.is_balance_live() or BL.is_balance_game()
			or BL.has_custom_perks_live() or BL.has_custom_perks_game()
		local out = (any_on and type(val) == "string") and val or ""

		if out ~= last_pub_bl then
			pcall(sl.set_member_data, lobby.lobby, "hb_bl", out)
			last_pub_bl = out
		end
	end

	local function broadcast_loadout_screen(self)
		if (not BL.is_split_live() and not BL.is_balance_live() and not BL.has_custom_perks_live()) or self.is_proving_ground_trial then
			sync_member_bl("")

			return
		end

		local players = self.parent and self.parent.players
		local menus = self.option_menus

		if type(players) ~= "table" or type(menus) ~= "table" then
			return
		end

		local parts = {}
		local first_perk = nil

		for idx, pl in ipairs(players) do
			local go = type(pl) == "table" and pl.player_go
			local m = menus[idx]

			if go and go:exists() and go:owned() and type(m) == "table" and type(m.hb_bl) == "table" then
				local st = m.hb_bl
				local lm = m.loadout_menu
				local pk = st.custom_perk or (lm and lm[1] and type(lm[1].item) == "table" and lm[1].item.name) or ""
				local side = st.shown_sidearm or st.sidearm or "weapon_pistol"
				local gren = st.shown_grenade or st.grenade or "grenade_frag"

				parts[#parts + 1] = string.format("%d:%s|%s|%s", idx, pk, side, gren)

				if not first_perk and pk ~= "" then
					first_perk = pk
				end
			end
		end

		if #parts > 0 then
			sync_member_bl(table.concat(parts, ","))

			if first_perk then
				sync_member_perk(first_perk)
			end
		end
	end

	-- 安全读取 GameObject 字段：必须先校验 player_go:has(field) 再调 :get(field)。
	-- Bitsquid 引擎底层 GameSession.game_object_field 在字段不存在于该对象 schema 时（例如对局内 player_mission 读 perk_index）
	-- 会返回 -1 并直接做无符号越界寻址（+16GB 读违例），引发 C++ 层直接闪退，Lua pcall 无法拦截。
	local function safe_go_get(go, field)
		if type(go) ~= "table" or type(go.exists) ~= "function" or type(go.get) ~= "function" then
			return false, nil
		end

		local ok_e, exists = pcall(go.exists, go)

		if not ok_e or not exists then
			return false, nil
		end

		if type(go.has) ~= "function" then
			return false, nil
		end

		local ok_h, has = pcall(go.has, go, field)

		if not ok_h or not has then
			return false, nil
		end

		return pcall(go.get, go, field)
	end

	-- 读取任意玩家（含远端队友）在「更好的战略配备」下同步的 (perk, sidearm, grenade)
	function BL.get_peer_selection(player_go)
		local lock_p = host_rule_val("perks")
		local lock_s = host_rule_val("sidearm")
		local lock_g = host_rule_val("grenade")
		local perk, sidearm, grenade = nil, "weapon_pistol", "grenade_frag"

		if type(player_go) == "table" and player_go.exists and player_go:exists() then
			-- 1) 读 Steam 成员数据 hb_bl（实时同步，兼容同机分屏多槽位）
			local ng = rawget(_G, "NetworkGlobal")
			local lobby = type(ng) == "table" and ng.lobby
			local sl = rawget(_G, "SteamLobby")

			if type(lobby) == "table" and lobby.lobby and lobby.backend_type == "STEAM"
					and type(sl) == "table" and type(sl.member_data) == "function" then
				local ok_o, peer = pcall(player_go.owner, player_go)
				local ok_i, slot_idx = safe_go_get(player_go, "index")

				if ok_o and peer then
					local ok_m, raw = pcall(sl.member_data, lobby.lobby, peer, "hb_bl")

					if ok_m and type(raw) == "string" and raw ~= "" then
						local matched_pk, matched_s, matched_g
						local first_pk, first_s, first_g

						for entry in raw:gmatch("[^,]+") do
							local s_idx, pk, sd, gr = entry:match("^(%d+):([^|]*)|([^|]*)|([^|]*)$")

							if s_idx then
								if not first_s then
									first_pk, first_s, first_g = pk, sd, gr
								end

								if ok_i and tonumber(s_idx) == slot_idx then
									matched_pk, matched_s, matched_g = pk, sd, gr

									break
								end
							end
						end

						local use_pk = matched_pk or first_pk
						local use_s = matched_s or first_s
						local use_g = matched_g or first_g

						if type(use_pk) == "string" and use_pk ~= "" then
							perk = use_pk
						end

						if BL.SIDEARM_MAP[use_s] then
							sidearm = use_s
						end

						if BL.GRENADE_MAP[use_g] then
							grenade = use_g
						end
					end

					-- 若 hb_bl 缺失或其中的天赋字段为空，继续兜底读 hb_perk
					if not perk then
						local ok_pk, pk_only = pcall(sl.member_data, lobby.lobby, peer, "hb_perk")

						if ok_pk and type(pk_only) == "string" and pk_only ~= "" then
							perk = pk_only
						end
					end
				end
			end

			-- 2) 兜底：仅在存在 perk_index 字段的选装备菜单对象（player_menu）上推断原版副武器/手雷天赋；
			--    局内 player_mission 对象不含 perk_index 字段，绝不能直接调 GameObject:get("perk_index")！
			if not perk then
				local ok_pi, pi = safe_go_get(player_go, "perk_index")
				local pdef = ok_pi and type(pi) == "number" and pi > 0 and LoadoutSettings and LoadoutSettings.perks and LoadoutSettings.perks[pi]

				if type(pdef) == "table" and type(pdef.name) == "string" then
					if BL.SIDEARM_MAP[pdef.name] then
						sidearm = pdef.name
					elseif BL.GRENADE_MAP[pdef.name] then
						grenade = pdef.name
					else
						perk = pdef.name
					end
				end
			end
		end

		if lock_p and lock_p ~= "?" then
			perk = lock_p
		end

		if lock_s and lock_s ~= "?" and BL.SIDEARM_MAP[lock_s] then
			sidearm = lock_s
		end

		if lock_g and lock_g ~= "?" and BL.GRENADE_MAP[lock_g] then
			grenade = lock_g
		end

		return perk, sidearm, grenade
	end

	-- 统一解析远端队友的真实天赋/副武器/手雷（展示时不以本机 bal_on 门控，防止队友选新/自定义天赋时在客机退回默认的「红外瞄准镜」）
	local function resolve_remote_selection(player_go)
		local r_perk, r_side, r_gren = BL.get_peer_selection(player_go)
		local _, r_cmap = BL.get_custom_perks()
		local r_extra = type(r_perk) == "string" and (BL.EXTRA_PERK_MAP[r_perk] or r_cmap[r_perk]) or nil
		local remote_perk_override = nil

		if r_perk and r_extra then
			remote_perk_override = {
				name = r_perk,
				icon = r_extra.icon,
			}
		elseif r_perk and type(LoadoutSettings) == "table" and type(LoadoutSettings.perks) == "table" then
			local p_id = LoadoutSettings.get_item_id_by_name and LoadoutSettings.get_item_id_by_name("perks", r_perk)

			if p_id and p_id > 0 and LoadoutSettings.perks[p_id] then
				remote_perk_override = LoadoutSettings.perks[p_id]
			end
		end

		return remote_perk_override, r_side, r_gren
	end

	local function ensure_clippable_extra_icons(gui)
		if type(gui) ~= "table" or type(gui.clippable_materials) ~= "table" then
			return
		end

		gui.clippable_materials.perk_grenade_frag_01 = true

		for _, ep in ipairs(BL.EXTRA_PERKS) do
			if type(ep.icon) == "string" then
				gui.clippable_materials[ep.icon] = true
			end
		end

		for _, ic in ipairs(BL.CUSTOM_ICON_NAMES) do
			gui.clippable_materials[ic] = true
		end
	end

	--------------------------------------------------------------------------
	-- 绘制扩展主菜单（去掉分区小标题，天赋/主武器恢复原版尺寸，中间并排副武器+手雷图标）
	-- 同时支持本机（可交互）与远端队友（只读展示，同步显示其副武器/手雷/新天赋）
	--------------------------------------------------------------------------
	local function draw_better_menu(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, is_mine)
		-- 将自定义图标材质登记进 HdGui.clippable_materials，使原版 draw_perks / 子菜单的 set_clip_region
		-- 正常同步 clip_pos / clip_size，上下滚动时严格裁切、绝不突出到标题上方或描述下方
		ensure_clippable_extra_icons(gui)

		hd_gui:set_clip_region({ 10, 100, w - 20, 2000 })
		hd_gui:set_current_font("body_large")

		local pidx = player_go:get("index")
		local pad = self.parent.players[pidx] and self.parent.players[pidx].pad_number
		local ui_scale = hd_gui.ui_scale
		local st
		local remote_perk_override

		if is_mine then
			st = ensure_menu_state(self, m, pad)
			apply_perk_filter(m, st, true, BL.is_balance_live())
			pcall(broadcast_loadout_screen, self)

			-- 若处于自定义的副武器/手雷子菜单
			if st.sub == "sidearm" or st.sub == "grenade" then
				draw_custom_submenu(self, dt, gui, hd_gui_s, w, h, z, m, pad)
				self:validate_scroll()

				return
			end

			-- 原版子菜单（天赋 / 主武器 / 战略配备）照常复用原版绘制
			if m.submenu == "perks" then
				self:draw_perks(dt, gui, hd_gui_s, w, h, z, m, pad)
				self:validate_scroll()

				return
			elseif m.submenu == "primary_weapon" then
				self:draw_primary_weapon(dt, gui, hd_gui_s, w, h, z, m, pad)
				self:validate_scroll()

				return
			elseif m.submenu == "stratagems" then
				self:draw_stratagems(dt, gui, hd_gui_s, w, h, z, m, pad)
				self:validate_scroll()

				return
			end
		else
			local r_override, r_side, r_gren = resolve_remote_selection(player_go)

			st = {
				shown_sidearm = r_side,
				shown_grenade = r_gren,
				focus = nil,
				sub = nil,
				hover = nil,
			}
			remote_perk_override = r_override
		end

		-- ---- 主面板绘制（无分区标题，天赋/主武器原版 90px 尺寸，副武器+手雷并排纯图标） ----
		st.hover = nil

		gui:set_clip_region()
		gui:set_current_font("body_large")
		gui:set_ignore_size_scale(true)

		local lvl_w, lvl_h = gui:get_text_extents(tostring(profile.level))

		gui:set_ignore_size_scale(false)
		gui:text(tostring(profile.level), Vector3(2, h - lvl_h - 6, z + 100), Color(255, 240, 175, 80))

		local title_str = LocalizationManager:string(profile.title)

		gui:set_ignore_size_scale(true)

		local title_lines = gui:get_text_box_strings(title_str, 210)

		gui:set_ignore_size_scale(false)

		local ty = 0

		for _, line in ipairs(title_lines) do
			gui:text(line, Vector3(2 + lvl_w, h - lvl_h - 6 + ty, z + 100))
			ty = ty - 16
		end

		gui:image("loadout_skull_01", Vector3(0, h - 140, z - 1), Vector2(232, 120), nil, Vector2(0, 0), Vector2(-1, 1))

		local lm = m.loadout_menu
		local sel_pos, sel_sz, sel_box_img, sel_col
		local fav_hover_pos, fav_sel_pos
		local fav_sz = Vector2(45, 40)
		local y_fav_box = h - 102
		local y_fav = y_fav_box + 4
		local fx0 = w - 235

		gui:image("listbox_01", Vector3(5, y_fav_box, z), Vector2(w - 10, 48), Color(160, 255, 255, 255))

		local fav_icons = {
			{ "loadout_fav_closed_01", "loadout_fav_open_01" },
			{ "loadout_fav_closed_02", "loadout_fav_open_02" },
			{ "loadout_fav_closed_03", "loadout_fav_open_03" },
			{ "loadout_random_unselected", "loadout_random_selected" },
		}

		for fi = 1, 4 do
			local fp = Vector3(fx0 + (fi - 1) * 60, y_fav, z + 10 + fi)

			if is_mine and m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, fp, fav_sz, pad) then
				m.loadout_hover_index_cursor = fi
				fav_hover_pos = fp
				st.hover = nil
			end

			local ic = fav_icons[fi][1]

			if m.loadout_index == fi then
				fav_sel_pos = fp
				ic = fav_icons[fi][2]
			end

			gui:image(ic, fp, fav_sz, Color(255, 255, 255, 255))
		end

		local blink = self.parent.selection_blink
		local oblink = self.parent.selection_outline_blink

		-- 1) 天赋框（恢复原版 90px 高度 + 原版 perk_icon_size）
		local perk_item = remote_perk_override or lm[1].item
		local y_perk = y_fav_box - 94
		local perk_pos = Vector3(5, y_perk, z)
		local perk_sz = Vector2(w - 10, 90)
		local is_remote_rand = (not is_mine) and (player_go:get("using_random_loadout") == true)
		local perk_rand = (is_remote_rand and not slot_is_locked("perks")) or slot_is_random(m, "perks")
		local perk_lock = slot_is_locked("perks")

		gui:image("listbox_01", perk_pos, perk_sz, Color(120, 255, 255, 255))

		if perk_rand then
			gui:image("loadout_random_primary", Vector3(w / 2 - 80, y_perk + 10, z + 1), Vector2(160, 56))
			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(10, y_perk + 70, 0), LocalizationManager:string("random_loadout"), (w - 30) * ui_scale, st.focus == nil and m.current_selection_index == 1, dt)
		elseif perk_item then
			local pi_sz = Vector2(unpack(self.perk_icon_size))

			pcall(gui.image, gui, perk_item.icon, Vector3(w / 2 - 120, y_perk + 5, z + 1), pi_sz)

			local _, cmap_draw = BL.get_custom_perks()
			local pname = (BL.EXTRA_PERK_MAP[perk_item.name] and BL.EXTRA_PERK_MAP[perk_item.name].zh)
				or (cmap_draw[perk_item.name] and cmap_draw[perk_item.name].zh)
				or LocalizationManager:string(perk_item.name)

			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(10, y_perk + 70, 0), pname, (w - 30) * ui_scale, st.focus == nil and m.current_selection_index == 1, dt)
		end

		if perk_lock then
			gui:image("icon_lock_big", Vector3(215, y_perk + 65, z + 11), Vector2(30, 30), Color(255, 255, 255, 255))
			gui:image("listbox_01", Vector3(5, y_perk, z + 10), perk_sz, Color(120, 255, 255, 255))
		end

		if is_mine and st.focus == nil and m.current_selection_index == 1 then
			sel_pos, sel_sz, sel_box_img, sel_col = perk_pos, perk_sz, "selectionbox_01", Color(200 - 80 * blink, 255, 255, 255)
		end

		if is_mine and m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, perk_pos, perk_sz, pad) then
			m.current_selection_index_cursor = 1
			st.hover = nil

			if self.cursor_moved then
				st.focus = nil
			end
		end

		-- 2) 主武器框（恢复原版 90px 高度 + 原版 primary_weapon_icon_size）
		local prim_item = lm[2].item
		local y_prim = y_perk - 94
		local prim_pos = Vector3(5, y_prim, z)
		local prim_sz = Vector2(w - 10, 90)
		local prim_rand = (is_remote_rand and not slot_is_locked("primary_weapon")) or slot_is_random(m, "primary_weapon")
		local prim_lock = slot_is_locked("primary_weapon")

		gui:image("listbox_01", prim_pos, prim_sz, Color(120, 255, 255, 255))

		if prim_rand then
			gui:image("loadout_random_primary", Vector3(w / 2 - 80, y_prim + 5, z + 1), Vector2(160, 56))
			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(10, y_prim + 70, 0), LocalizationManager:string("random_loadout"), (w - 30) * ui_scale, st.focus == nil and m.current_selection_index == 2, dt)
		else
			local upv = prim_item and (m.item_upgrades[prim_item.name] or lm[2].upgrade_value or 0) or 0
			local wname = prim_item and LocalizationManager:string(prim_item.name) or LocalizationManager:string("no_primary")
			local usz = Vector2(unpack(self.upgrade_icon_size))

			if prim_item and prim_item.icon then
				local pw = Vector2(unpack(self.primary_weapon_icon_size))

				gui:image(prim_item.icon, Vector3(w / 2 - pw.x / 2 - usz.x, y_prim + 5, z + 1), pw)
			end

			if prim_item and prim_item.upgrades then
				for ui, up in ipairs(prim_item.upgrades) do
					local uic = BitAux.is_bit_set(upv, ui) and up.upgrade_icon or "weapon_upgrade_empty_slot"

					gui:image(uic, Vector3(w - usz.x - 10 - (ui - 1) * (usz.x + 2), y_prim + 5, z + 1), usz)
				end
			end

			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(10, y_prim + 70, 0), wname, (w - 30) * ui_scale, st.focus == nil and m.current_selection_index == 2, dt)
		end

		if prim_lock then
			gui:image("icon_lock_big", Vector3(215, y_prim + 65, z + 11), Vector2(30, 30), Color(255, 255, 255, 255))
			gui:image("listbox_01", Vector3(5, y_prim, z + 10), prim_sz, Color(120, 255, 255, 255))
		end

		if is_mine and st.focus == nil and m.current_selection_index == 2 then
			sel_pos, sel_sz, sel_box_img, sel_col = prim_pos, prim_sz, "selectionbox_01", Color(200 - 80 * blink, 255, 255, 255)
		end

		if is_mine and m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, prim_pos, prim_sz, pad) then
			m.current_selection_index_cursor = 2
			st.hover = nil

			if self.cursor_moved then
				st.focus = nil
			end
		end

		-- 3) 并排两格：左侧副武器 + 右侧手雷（独立裁切防长名字越界串格，选中时允许横向滚动）
		local half_w = math.floor((w - 14) / 2)
		local ex_h = 64
		local y_ex = y_prim - ex_h - 4
		local left_pos = Vector3(5, y_ex, z)
		local right_pos = Vector3(5 + half_w + 4, y_ex, z)
		local ex_sz = Vector2(half_w, ex_h)
		local ex_name_y = y_ex + ex_h - 19
		local ex_icon_h = ex_h - 22

		-- 左格：副武器
		local s_def = BL.SIDEARM_MAP[st.shown_sidearm] or BL.SIDEARMS[1]
		local s_rand = (is_remote_rand and not slot_is_locked("sidearm")) or slot_is_random(m, "sidearm")
		local s_lock = slot_is_locked("sidearm")

		gui:image("listbox_01", left_pos, ex_sz, Color(120, 255, 255, 255))
		hd_gui:set_clip_region({ left_pos.x + 4, y_ex, half_w - 8, ex_h })

		if s_rand then
			gui:image("loadout_random", Vector3(left_pos.x + (half_w - 36) * 0.5, left_pos.y + 3, z + 2), Vector2(36, 36))
			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(left_pos.x + 5, ex_name_y, 0), LocalizationManager:string("random_loadout"), (half_w - 10) * ui_scale, is_mine and st.focus == "sidearm", dt)
		else
			draw_fit_icon(self, gui, s_def.icon, left_pos.x, left_pos.y + 2, half_w, ex_icon_h, z + 2)
			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(left_pos.x + 5, ex_name_y, 0), s_def.zh, (half_w - 10) * ui_scale, is_mine and st.focus == "sidearm", dt)
		end

		if s_lock then
			gui:image("icon_lock_small", Vector3(left_pos.x + half_w - 22, left_pos.y + ex_h - 22, z + 13), Vector2(18, 18), Color(255, 255, 255, 255))
			gui:image("listbox_01", Vector3(left_pos.x, left_pos.y, z + 10), ex_sz, Color(115, 255, 255, 255))
		end

		if is_mine and st.focus == "sidearm" then
			sel_pos, sel_sz, sel_box_img, sel_col = left_pos, ex_sz, "selectionbox_01", Color(200 - 80 * blink, 255, 255, 255)
		end

		if is_mine and m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, left_pos, ex_sz, pad) then
			st.hover = "sidearm"
			m.current_selection_index_cursor = nil
			m.loadout_hover_index_cursor = nil

			if self.cursor_moved and st.focus ~= "sidearm" then
				st.focus = "sidearm"
				pcall(self.play_sound_scroll, self, nil, pad)
			end
		end

		-- 右格：手雷
		local g_def = BL.GRENADE_MAP[st.shown_grenade] or BL.GRENADES[1]
		local g_rand = (is_remote_rand and not slot_is_locked("grenade")) or slot_is_random(m, "grenade")
		local g_lock = slot_is_locked("grenade")

		gui:image("listbox_01", right_pos, ex_sz, Color(120, 255, 255, 255))
		hd_gui:set_clip_region({ right_pos.x + 4, y_ex, half_w - 8, ex_h })

		if g_rand then
			gui:image("loadout_random", Vector3(right_pos.x + (half_w - 36) * 0.5, right_pos.y + 3, z + 2), Vector2(36, 36))
			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(right_pos.x + 5, ex_name_y, 0), LocalizationManager:string("random_loadout"), (half_w - 10) * ui_scale, is_mine and st.focus == "grenade", dt)
		else
			draw_fit_icon(self, gui, g_def.icon, right_pos.x, right_pos.y + 2, half_w, ex_icon_h, z + 2)
			self:draw_selection_scroll_hd_gui(hd_gui, z + 2, Vector3(right_pos.x + 5, ex_name_y, 0), g_def.zh, (half_w - 10) * ui_scale, is_mine and st.focus == "grenade", dt)
		end

		hd_gui:set_clip_region({ 10, 100, w - 20, 2000 })

		if g_lock then
			gui:image("icon_lock_small", Vector3(right_pos.x + half_w - 22, right_pos.y + ex_h - 22, z + 13), Vector2(18, 18), Color(255, 255, 255, 255))
			gui:image("listbox_01", Vector3(right_pos.x, right_pos.y, z + 10), ex_sz, Color(115, 255, 255, 255))
		end

		if is_mine and st.focus == "grenade" then
			sel_pos, sel_sz, sel_box_img, sel_col = right_pos, ex_sz, "selectionbox_01", Color(200 - 80 * blink, 255, 255, 255)
		end

		if is_mine and m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, right_pos, ex_sz, pad) then
			st.hover = "grenade"
			m.current_selection_index_cursor = nil
			m.loadout_hover_index_cursor = nil

			if self.cursor_moved and st.focus ~= "grenade" then
				st.focus = "grenade"
				pcall(self.play_sound_scroll, self, nil, pad)
			end
		end

		-- 4) 战略配备 4 格（恢复原版 60px 高度，无标题文字）
		local y_st_box = y_ex - 64
		local sx = 10

		for idx, entry in ipairs(lm) do
			if entry.type == "stratagems" then
				local s_item = entry.item
				local sup = s_item and (m.item_upgrades[s_item.name] or entry.upgrade_value or 0) or 0

				-- 远端队友栏兜底：若原版首帧尚未把 player_go 同步进 entry.item，直接从 player_go 读取战备与升级
				if not is_mine and not s_item and entry.id and type(LoadoutSettings) == "table" and type(LoadoutSettings.stratagems) == "table" then
					local ok_si, si = safe_go_get(player_go, "stratagem" .. tostring(entry.id) .. "_index")

					if ok_si and type(si) == "number" and si > 0 and LoadoutSettings.stratagems[si] then
						s_item = LoadoutSettings.stratagems[si]

						local ok_su, su = safe_go_get(player_go, "stratagem" .. tostring(entry.id) .. "_upgrade")

						sup = (ok_su and type(su) == "number") and su or 0
					end
				end

				local isz = Vector2(unpack(self.stratagem_icon_size))

				if (is_remote_rand and not slot_is_locked("stratagems", entry.id)) or slot_is_random(m, "stratagems", entry.id) then
					gui:image("loadout_random", Vector3(sx, y_st_box + 5, z + 10), isz)
				elseif s_item then
					MenuScreenBase:draw_stratagem_icon(nil, gui, s_item, sup, Vector3(sx, y_st_box + 5, z + 10), isz)
				end

				if slot_is_locked("stratagems", entry.id) then
					gui:image("listbox_01", Vector3(sx, y_st_box + 5, z + 11), isz, Color(125, 255, 255, 255))
					gui:image("icon_lock_small", Vector3(sx + 31, y_st_box + 36, z + 12), Vector2(20, 20), Color(255, 255, 255, 255))
				end

				local bp = Vector3(sx - 4, y_st_box + 1, z)
				local bsz = Vector2(58, 58)

				if is_mine and st.focus == nil and m.current_selection_index == idx then
					sel_pos, sel_sz, sel_box_img, sel_col = bp, bsz, "selectionbox_outline_01", Color(255 - 120 * oblink, 255, 255, 255)
				end

				if is_mine and m.is_owned and m.enabled and MenuScreenBase.is_box_selected_by_cursor(self, gui, bp, bsz, pad) then
					m.current_selection_index_cursor = idx
					st.hover = nil

					if self.cursor_moved then
						st.focus = nil
					end
				end

				sx = sx + isz.x + 10
			end
		end

		gui:image("listbox_01", Vector3(5, y_st_box, z), Vector2(w - 10, 60), Color(120, 255, 255, 255))

		-- 5) 确认按钮（原版 30px 高度）
		gui:set_current_font("body_large")

		local btn_txt

		if m.enabled then
			btn_txt = player_go:owned() and LocalizationManager:string("loadout_confirm_loadout")
				or LocalizationManager:string("loadout_client_loadout_in_progress")
		else
			btn_txt = player_go:owned() and LocalizationManager:string("loadout_change_loadout")
				or LocalizationManager:string("loadout_client_loadout_done")
		end

		local y_btn = y_st_box - 34
		local tw = gui:get_text_extents(btn_txt, nil, nil, true)

		gui:text(btn_txt, Vector3(w / 2 - tw / 2, y_btn + 8, z + 100))

		if not m.enabled then
			gui:rect(Vector3(0, 0, z + 95), Vector2(w, h + 30), Color(150, 0, 0, 0))
		end

		local btn_pos = Vector3(5, y_btn, z)
		local btn_sz = Vector2(w - 10, 30)

		gui:image("listbox_01", btn_pos, btn_sz, Color(120, 255, 255, 255))
		gui:rect(Vector3(0, 0, z + 91), Vector2(w, h + 20), Color(100 * m.confirm_loadout_blink, 200, 200, 200))

		if is_mine and st.focus == nil and m.current_selection_index == #lm then
			sel_pos, sel_sz, sel_box_img, sel_col = btn_pos, btn_sz, "selectionbox_01", Color(200 - 80 * blink, 255, 255, 255)
		end

		if is_mine and m.is_owned and MenuScreenBase.is_box_selected_by_cursor(self, gui, btn_pos, btn_sz, pad) then
			m.current_selection_index_cursor = #lm
			st.hover = nil

			if self.cursor_moved then
				st.focus = nil
			end
		end

		-- 高亮选框 & 预设选框
		if sel_pos and sel_sz and sel_box_img then
			gui:image(sel_box_img, sel_pos, sel_sz, sel_col)
			gui:rect(sel_pos + Vector3(0, 0, 100), sel_sz, Color(200 * m.confirm_selection_blink, 200, 200, 200))
		end

		if fav_sel_pos then
			local fp = Vector3(fav_sel_pos.x - 6, fav_sel_pos.y - 4, fav_sel_pos.z - 2)
			local fsz = fav_sz + Vector2(11, 9)

			gui:image("selectionbox_outline_01", fp, fsz, Color(255 - 120 * oblink, 255, 255, 255))
			gui:rect(fp + Vector3(0, 0, 100), fsz, Color(50, 200, 200, 200))
		end

		if m.loadout_hover_index_cursor and fav_hover_pos then
			local fp = fav_hover_pos + Vector3(0, 0, 100)

			gui:image("selectionbox_outline_01", fp, fav_sz, Color(255 - 120 * oblink, 255, 255, 255))
			gui:rect(fp, fav_sz, Color(50, 200, 200, 200))
		end

		self:validate_scroll()
	end

	--------------------------------------------------------------------------
	-- 输入拦截：匹配原版 MenuScreenLoadout.handle_input(self, dt) 真实签名
	--------------------------------------------------------------------------
	local function open_custom_submenu(self, m, st, kind, pad)
		if slot_is_locked(kind) or slot_is_random(m, kind) then
			pcall(self.play_sound_back, self, nil, pad)

			return
		end

		local list = kind == "sidearm" and visible_sidearms(BL.is_balance_live()) or BL.GRENADES
		local cur = kind == "sidearm" and st.sidearm or st.grenade

		st.sub = kind
		st.focus = kind
		st.sub_idx = 1

		for idx, it in ipairs(list) do
			if it.id == cur then
				st.sub_idx = idx

				break
			end
		end

		st.sub_scroll = math.clamp(st.sub_idx - 1, 1, math.max(1, #list - 2))
		st.sub_hover = nil
		m.y_scroll_input_mouse = nil
		pcall(self.reset_description_scroll, self, m)
		pcall(self.play_sound_accept, self, nil, pad)
	end

	local function handle_player_custom_input(self, dt, m, pad, inp)
		local st = ensure_menu_state(self, m, pad)
		local bal_on = BL.is_balance_live()

		apply_perk_filter(m, st, true, bal_on)

		if not m.enabled or type(inp) ~= "table" or not inp.is_active then
			return false
		end

		-- A) 正在副武器 / 手雷子菜单中（复刻原版 draw_perks 的输入响应）
		if st.sub == "sidearm" or st.sub == "grenade" then
			pcall(MenuScreenBase.handle_input_cursor, self, inp, true)

			m.y_scroll_input = 0

			local clicked_scroll

			if pad == _G.KEYBOARD_MOUSE_PAD_NUMBER then
				clicked_scroll = MenuScreenBase.get_clicked_scroll_button(self, inp)
				self.force_scroll_items = nil
				self.force_scroll_description = nil
			end

			local list = st.sub == "sidearm" and visible_sidearms(bal_on) or BL.GRENADES
			local n = #list
			local max_scroll = math.max(1, n - 2)
			local back_clicked = pad == _G.KEYBOARD_MOUSE_PAD_NUMBER and MenuScreenBase.was_text_button_clicked(self, inp, "back")

			if inp.back or back_clicked then
				st.sub = nil
				st.sub_hover = nil
				pcall(self.play_sound_back, self, nil, pad)
			elseif inp.select or (inp.select_mouse and st.sub_hover ~= nil) then
				local chosen = list[st.sub_hover or st.sub_idx]

				if chosen and has_perk_unlocked(pad, chosen.req_perk, st.orig_unlocked) then
					if st.sub == "sidearm" then
						st.sidearm = chosen.id
					else
						st.grenade = chosen.id
					end

					local pref = get_pref(pad, m.loadout_index or 1)

					pref.sidearm, pref.grenade = st.sidearm, st.grenade
					save_prefs()
					m.confirm_selection_blink = 1
					st.sub = nil
					st.sub_hover = nil
					pcall(self.play_sound_accept, self, nil, pad)
				else
					pcall(self.play_sound_back, self, nil, pad)
				end
			elseif inp.up then
				st.sub_idx = st.sub_idx > 1 and (st.sub_idx - 1) or n
				st.sub_scroll = math.clamp(st.sub_idx - 1, 1, max_scroll)
				pcall(self.reset_description_scroll, self, m)
				pcall(self.play_sound_scroll, self, nil, pad)
			elseif inp.down then
				st.sub_idx = st.sub_idx < n and (st.sub_idx + 1) or 1
				st.sub_scroll = math.clamp(st.sub_idx - 1, 1, max_scroll)
				pcall(self.reset_description_scroll, self, m)
				pcall(self.play_sound_scroll, self, nil, pad)
			elseif inp.look and Vector3.length(inp.look) > 0.1 then
				m.y_scroll_input = inp.look.y
			elseif inp.scroll_up == 1 or inp.scroll_down == 1 or clicked_scroll then
				if inp.scroll_up == 1 or clicked_scroll == "scroll_up_items" or clicked_scroll == "scroll_up_description" then
					m.y_scroll_input_mouse = -1
				elseif inp.scroll_down == 1 or clicked_scroll == "scroll_down_items" or clicked_scroll == "scroll_down_description" then
					m.y_scroll_input_mouse = 1
				end

				if clicked_scroll == "scroll_up_items" or clicked_scroll == "scroll_down_items" then
					self.force_scroll_items = true
				elseif clicked_scroll == "scroll_up_description" or clicked_scroll == "scroll_down_description" then
					self.force_scroll_description = true
				end
			end

			return true
		end

		-- B) 主菜单（无原版 submenu）
		if not m.submenu then
			-- 鼠标左键直接点中副武器/手雷格 → 打开选择子菜单
			if inp.select_mouse and st.hover then
				open_custom_submenu(self, m, st, st.hover, pad)

				return true
			end

			-- 焦点当前在副武器 / 手雷格上的键盘与手柄导航
			if st.focus == "sidearm" or st.focus == "grenade" then
				if inp.left then
					st.focus = "sidearm"
					pcall(self.play_sound_scroll, self, nil, pad)

					return true
				elseif inp.right then
					st.focus = "grenade"
					pcall(self.play_sound_scroll, self, nil, pad)

					return true
				elseif inp.up then
					st.focus = nil
					m.current_selection_index = 2
					pcall(self.play_sound_scroll, self, nil, pad)

					return true
				elseif inp.down then
					local target = st.focus == "grenade" and 5 or 3

					st.focus = nil
					m.current_selection_index = target
					pcall(self.play_sound_scroll, self, nil, pad)

					return true
				elseif inp.select then
					open_custom_submenu(self, m, st, st.focus, pad)

					return true
				elseif inp.select_mouse and not st.hover then
					-- 鼠标点了其他原版格子或预设栏，交还原版处理
					st.focus = nil

					return false
				end
			else
				-- 从原版主武器按「下」→ 进入副武器格
				if m.current_selection_index == 2 and inp.down then
					st.focus = "sidearm"
					pcall(self.play_sound_scroll, self, nil, pad)

					return true
				end

				-- 从原版战备格（3..6）按「上」→ 进入副武器/手雷格
				if m.current_selection_index >= 3 and m.current_selection_index <= 6 and inp.up then
					st.focus = (m.current_selection_index >= 5) and "grenade" or "sidearm"
					pcall(self.play_sound_scroll, self, nil, pad)

					return true
				end
			end
		end

		return false
	end

	local function handle_custom_input(self, orig_handle_input, dt, ...)
		local split_on = BL.is_split_live()
		local bal_on = BL.is_balance_live()
		local clist, cmap, csig = BL.get_custom_perks()
		local cperk_on = #clist > 0

		if (not split_on and not bal_on and not cperk_on) or self.is_proving_ground_trial or type(self.option_menus) ~= "table" then
			return orig_handle_input(self, dt, ...)
		end

		-- 未开分槽但开了战备平衡或自定义天赋：保持原版 7 格交互，同时维持新天赋池与选中状态记录
		if not split_on and (bal_on or cperk_on) then
			local players = self.parent and self.parent.players or {}

			for i, m in ipairs(self.option_menus) do
				local pl = players[i]
				local go = pl and pl.player_go

				if type(m) == "table" and go and go:exists() and go:owned() then
					local st = ensure_menu_state(self, m, pl.pad_number)

					apply_perk_filter(m, st, false, bal_on, clist, csig)
				end
			end

			local res = { orig_handle_input(self, dt, ...) }

			for _, m in ipairs(self.option_menus) do
				if type(m) == "table" and m.hb_bl and m.loadout_menu and m.loadout_menu[1] and type(m.loadout_menu[1].item) == "table" then
					local pn = m.loadout_menu[1].item.name

					if BL.get_active_extra_perk_def(pn, bal_on, cmap) then
						m.hb_bl.custom_perk = pn
					else
						m.hb_bl.custom_perk = nil
					end
				end
			end

			return unpack(res)
		end

		local consumed_pads = {}
		local any_consumed = false
		local players = self.parent and self.parent.players or {}

		for i, m in ipairs(self.option_menus) do
			local pl = players[i]
			local go = pl and pl.player_go

			if type(m) == "table" and go and go:exists() and go:owned() then
				local pad = pl.pad_number

				if pad ~= nil then
					local ok_in, inp = pcall(MenuScreenBase.get_user_inputs, self, dt, pad)

					if ok_in and type(inp) == "table" and handle_player_custom_input(self, dt, m, pad, inp) then
						consumed_pads[pad] = true
						any_consumed = true
					end
				end
			end
		end

		local res

		if any_consumed then
			local orig_get = MenuScreenBase.get_user_inputs
			local dummy_in = { is_active = false, back = false, select = false, select_mouse = false }

			MenuScreenBase.get_user_inputs = function(scr, d, p, ...)
				if scr == self and consumed_pads[p] then
					return dummy_in
				end

				return orig_get(scr, d, p, ...)
			end

			local ret = { pcall(orig_handle_input, self, dt, ...) }

			MenuScreenBase.get_user_inputs = orig_get

			if ret[1] then
				res = { unpack(ret, 2) }
			else
				log("handle_input err: " .. tostring(ret[2]))
			end
		else
			res = { orig_handle_input(self, dt, ...) }
		end

		-- 玩家刚从原版天赋子菜单选中了一个天赋时，同步记录是否选了新天赋
		for _, m in ipairs(self.option_menus) do
			if type(m) == "table" and m.hb_bl and m.loadout_menu and m.loadout_menu[1] and type(m.loadout_menu[1].item) == "table" then
				local pn = m.loadout_menu[1].item.name

				if BL.get_active_extra_perk_def(pn, bal_on, cmap) then
					m.hb_bl.custom_perk = pn
				elseif not BL.SPLIT_PERKS[pn] then
					m.hb_bl.custom_perk = nil
				end
			end
		end

		if res then
			return unpack(res)
		end
	end

	--------------------------------------------------------------------------
	-- 挂钩 MenuScreenLoadout
	--------------------------------------------------------------------------
	local function hook_menu()
		local cls = rawget(_G, "MenuScreenLoadout")

		if type(cls) ~= "table" or rawget(cls, "_hb_better_loadout") then
			return
		end

		local o_enter = cls.on_enter
		local o_draw = cls.draw_menu
		local o_input = cls.handle_input
		local o_view = cls.update_loadout_view
		local o_exit = cls.on_exit

		if type(o_draw) ~= "function" or type(o_input) ~= "function" then
			return
		end

		if type(o_enter) == "function" then
			cls.on_enter = function(self, ...)
				BL._menu_enter_t = now_sec_bl()
				pcall(refresh_guest_sync)

				return o_enter(self, ...)
			end
		end

		local function call_vanilla_draw_with_remote_perk(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, mine, ...)
			if not mine and not self.is_proving_ground_trial and type(m) == "table" and type(m.loadout_menu) == "table" and type(m.loadout_menu[1]) == "table" then
				local r_override = resolve_remote_selection(player_go)

				if r_override then
					ensure_clippable_extra_icons(gui)

					local saved_item = m.loadout_menu[1].item

					m.loadout_menu[1].item = r_override

					local res = { pcall(o_draw, self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, ...) }

					m.loadout_menu[1].item = saved_item

					if not res[1] then
						error(res[2], 0)
					end

					return unpack(res, 2)
				end
			end

			return o_draw(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, ...)
		end

		cls.draw_menu = function(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, ...)
			local mine = true

			if type(player_go) == "table" and type(player_go.owned) == "function" then
				local ok, yes = pcall(player_go.owned, player_go)

				mine = not ok or yes == true
			end

			local split_on = BL.is_split_live()
			local bal_on = BL.is_balance_live()
			local clist, _, csig = BL.get_custom_perks()
			local cperk_on = #clist > 0

			if split_on and not self.is_proving_ground_trial then
				-- 2026-12-03：每一栏按那个玩家实际受的房主规则画锁 / ???（队友没跟规则就照他自己的）
				local hl = rawget(_G, "HellBoxHostLoadout")

				if type(hl) == "table" and type(hl.with_column) == "function" then
					return hl.with_column(player_go, draw_better_menu, self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, mine)
				end

				return draw_better_menu(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, mine)
			end

			if (bal_on or cperk_on) and not self.is_proving_ground_trial then
				-- 未开分槽但开了战备平衡或自定义天赋：保持原版 7 格绘制，同时开放额外天赋可选、图标裁切与远端队友新天赋展示
				ensure_clippable_extra_icons(gui)

				if mine and type(m) == "table" then
					local pidx = player_go and player_go.get and player_go:get("index")
					local pad = self.parent and self.parent.players and pidx and self.parent.players[pidx] and self.parent.players[pidx].pad_number
					local st = ensure_menu_state(self, m, pad)

					apply_perk_filter(m, st, false, bal_on, clist, csig)
					pcall(broadcast_loadout_screen, self)
				end

				return call_vanilla_draw_with_remote_perk(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, mine, ...)
			end

			-- 全部开关都关时恢复原版天赋池、净化额外天赋格并清空同步数据
			-- 客机刚打开选装备界面前 2.5s 若房间同步尚未就绪，跳过破坏性清理以免误清预设天赋
			local hp_now = rawget(_G, "HellBoxPlay")
			local guest_warming = type(hp_now) == "table" and hp_now.role == "guest"
				and (hp_now.host_state == nil or hp_now.host_state == "err")
				and (now_sec_bl() - (BL._menu_enter_t or 0)) < 2.5

			if mine and type(m) == "table" and not guest_warming then
				if m.hb_bl then
					apply_perk_filter(m, m.hb_bl, false, false, {}, "")
				end

				sanitize_extra_perk_slot(m)
			end

			if mine and not guest_warming then
				sync_member_bl("")
			end

			return call_vanilla_draw_with_remote_perk(self, dt, gui, hd_gui_s, hd_gui, w, h, z, m, profile, player_go, mine, ...)
		end

		cls.handle_input = function(self, input, m, ...)
			return handle_custom_input(self, o_input, input, m, ...)
		end

		if type(o_view) == "function" then
			cls.update_loadout_view = function(self, m, ...)
				if (BL.is_split_live() or BL.is_balance_live() or BL.has_custom_perks_live()) and type(m) == "table" and m.hb_bl then
					pcall(snapshot_and_sanitize_menu, m)
					m.hb_bl.last_fav = nil
				elseif type(m) == "table" then
					pcall(sanitize_extra_perk_slot, m)
				end

				return o_view(self, m, ...)
			end
		end

		if type(o_exit) == "function" then
			cls.on_exit = function(self, ...)
				if type(self.option_menus) == "table" then
					local split_on = BL.is_split_live()
					local bal_on = BL.is_balance_live()
					local cperk_on = BL.has_custom_perks_live()

					if (split_on or bal_on or cperk_on) and not self.is_proving_ground_trial then
						pcall(draw_random_extras, self)

						local saved_groups = {}

						for _, m in ipairs(self.option_menus) do
							pcall(snapshot_and_sanitize_menu, m)

							local avp = type(m) == "table" and m.available_items and m.available_items.perks
							local st = type(m) == "table" and m.hb_bl

							if type(avp) == "table" and type(avp.groups) == "table" then
								saved_groups[avp] = avp.groups
								avp.groups = build_vanilla_perk_groups(st, avp.groups, split_on)
							end
						end

						local res = { pcall(o_exit, self, ...) }

						for avp, orig_g in pairs(saved_groups) do
							avp.groups = orig_g
						end

						if not res[1] then
							error(res[2], 0)
						end

						pcall(sync_drawn_perks_after_exit, self)

						return unpack(res, 2)
					else
						for _, m in ipairs(self.option_menus) do
							if type(m) == "table" and m.hb_bl then
								pcall(apply_perk_filter, m, m.hb_bl, false, false, {}, "")
							end

							pcall(sanitize_extra_perk_slot, m)
						end
					end
				end

				return o_exit(self, ...)
			end
		end

		cls._hb_better_loadout = true
	end

	--------------------------------------------------------------------------
	-- 出生发装（副武器、手雷、真实天赋绑定）+ 房间成员天赋同步
	--------------------------------------------------------------------------
	-- 和原版 InventoryComponent 出生发装读同一个存档开关：这次出生用不用随机配装
	local function uses_random_loadout(pad)
		local ok, yes = pcall(function()
			local sm = rawget(_G, "SaveManager")
			local gs = rawget(_G, "GameSettings")

			if type(sm) ~= "table" then
				return false
			end

			if rawget(_G, "IS_PS4") or (type(gs) == "table" and pad == gs.get_main_pad_number()) then
				return sm:user_get("use_random_loadout", UserManager:get_user_id(pad)) and true or false
			end

			return sm:get("use_random_loadout_" .. tostring(pad)) and true or false
		end)

		return ok and yes == true
	end

	local function resolve_player_selection(pad)
		pad = pad or 1

		local drawn = BL.drawn_extra[pad] or {}
		local sel = BL.active_sel[pad]

		if not sel then
			local pref = get_pref(pad, 1)

			sel = {
				perk = pref.perk,
				sidearm = pref.sidearm or "weapon_pistol",
				grenade = pref.grenade or "grenade_frag",
			}
		end

		local lock_p = host_rule_val("perks")
		local lock_s = host_rule_val("sidearm")
		local lock_g = host_rule_val("grenade")

		-- 上次抽的随机结果只在这次确实是随机时才用（整套随机看原版存档开关，单格看房主「?」），
		-- 否则跳过选装备界面快开时会拿上一局的随机天赋叠在原版预设天赋上
		local rnd = uses_random_loadout(pad)
		local d_perk = (rnd or lock_p == "?") and drawn.perk or nil
		local d_side = (rnd or lock_s == "?") and drawn.sidearm or nil
		local d_gren = (rnd or lock_g == "?") and drawn.grenade or nil

		local perk = (lock_p and lock_p ~= "?" and lock_p) or d_perk or sel.perk
		local sidearm = (lock_s and lock_s ~= "?" and lock_s) or d_side or sel.sidearm or "weapon_pistol"
		local grenade = (lock_g and lock_g ~= "?" and lock_g) or d_gren or sel.grenade or "grenade_frag"

		local bal_active = BL.is_balance_game() or BL.is_balance_live()
		local split_active = BL.is_split_game() or BL.is_split_live()
		local _, cmap = BL.get_custom_perks()

		if type(perk) == "string" and BL.is_any_extra_perk(perk) and not BL.get_active_extra_perk_def(perk, bal_active, cmap) then
			perk = nil
		end

		if not split_active and not bal_active and sidearm == "weapon_saber" then
			sidearm = "weapon_pistol"
		end

		return perk, sidearm, grenade
	end

	BL.resolve_player_selection = resolve_player_selection

	-- 采集本局各玩家的真实天赋映射，供 netrec.lua 写入 .nrec 文件头（格式：slot:peer=perk;...）
	function BL.collect_replay_perks(state)
		local parts = {}
		local seen = {}

		if type(state) == "table" and type(state.players) == "table" then
			for _, p in pairs(state.players) do
				local go = type(p) == "table" and p.player_go or nil
				local ok_e, exists = pcall(function()
					return go and go:exists()
				end)

				if ok_e and exists then
					local ok_i, s_idx = pcall(function()
						return go:has("index") and go:get("index")
					end)
					local ok_o, peer = pcall(function()
						return go:owner()
					end)
					local ok_a, av = safe_go_get(go, "avatar_unit")
					local pk = nil

					if ok_a and av and Unit.alive(av) then
						pk = BL.get_unit_perk(av, state)
					end

					if (not pk or pk == "") and type(BL.get_peer_selection) == "function" then
						local ok_p, sel_pk = pcall(BL.get_peer_selection, go)

						if ok_p and type(sel_pk) == "string" and sel_pk ~= "" then
							pk = sel_pk
						end
					end

					if type(pk) == "string" and pk ~= "" then
						local slot_n = (ok_i and tonumber(s_idx)) or 0
						local peer_s = (ok_o and peer ~= nil) and tostring(peer):gsub("[;=:\r\n]", "") or ""
						local key = tostring(slot_n) .. ":" .. peer_s

						if not seen[key] then
							seen[key] = true
							parts[#parts + 1] = key .. "=" .. pk:gsub("[;\r\n]", "")
						end
					end
				end
			end
		end

		return table.concat(parts, ";")
	end

	-- 回放期查找指定潜兵对应的录制真实天赋（优先实时 REC.HB_STATE，其次文件头 replay_perks）
	local function lookup_replay_unit_perk(unit, state, bal_replay)
		local np = rawget(_G, "HellBoxNetPlayState")

		if type(np) ~= "table" or np.active ~= true then
			return nil
		end

		local slot_n, peer_s = nil, nil

		if type(state) == "table" and type(state.players) == "table" then
			for _, p in pairs(state.players) do
				local go = type(p) == "table" and p.player_go or nil
				local ok, av = safe_go_get(go, "avatar_unit")

				if ok and av == unit then
					local ok_i, si = pcall(function()
						return go:has("index") and go:get("index")
					end)
					local ok_o, po = pcall(function()
						return go:owner()
					end)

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

		local hs = np.hb_state

		if type(hs) == "table" and type(hs.perks) == "table" then
			for _, entry in ipairs(hs.perks) do
				if type(entry) == "table" and type(entry.perk) == "string" and entry.perk ~= "" then
					if (slot_n and entry.slot == slot_n)
							or (peer_s and (entry.mapped_peer == peer_s or entry.peer_id == peer_s)) then
						if bal_replay or not BL.EXTRA_PERK_MAP[entry.perk] then
							return entry.perk
						end
					end
				end
			end
		end

		local rp = np.replay_perks

		if type(rp) == "table" then
			local pk = (slot_n and rp.by_slot and rp.by_slot[slot_n])
				or (peer_s and rp.by_peer and rp.by_peer[peer_s])
				or nil

			if type(pk) == "string" and pk ~= "" and (bal_replay or not BL.EXTRA_PERK_MAP[pk]) then
				return pk
			end
		end

		return nil
	end

	-- 查询指定潜兵单位的真实天赋名（本机直接读状态，远端队友读 Steam member_data，回放读录制映射，兜底读单位同步 inventory.perk）
	function BL.get_unit_perk(unit, state)
		if not unit or not Unit.alive(unit) then
			return nil
		end

		if BL.is_replaying() then
			local bal_replay = BL.is_balance_replay()
			local rpk = lookup_replay_unit_perk(unit, state, bal_replay)

			if type(rpk) == "string" and rpk ~= "" then
				return rpk
			end
		end

		local bal_on = BL.is_balance_game()
		local _, cmap = BL.get_custom_perks()
		local function perk_allowed(pk)
			if type(pk) ~= "string" or pk == "" then
				return false
			end
			if BL.is_any_extra_perk(pk) then
				return BL.get_active_extra_perk_def(pk, bal_on, cmap) ~= nil
			end
			return true
		end

		if EntityAux.has_component(unit, "character") then
			local st = EntityAux.state_master(unit, "character")

			if type(st) == "table" and st.hb_better_perk then
				if perk_allowed(st.hb_better_perk) then
					return st.hb_better_perk
				end
			end
		end

		-- 查远端客机成员数据（优先读 hb_bl，兜底 hb_perk）
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = type(ng) == "table" and ng.lobby
		local sl = rawget(_G, "SteamLobby")

		if type(state) == "table" and type(lobby) == "table" and lobby.lobby and lobby.backend_type == "STEAM"
				and type(sl) == "table" and type(sl.member_data) == "function" then
			for _, p in pairs(state.players or {}) do
				local go = p.player_go
				local ok, av = safe_go_get(go, "avatar_unit")

				if ok and av == unit then
					local pk = BL.get_peer_selection(go)

					if perk_allowed(pk) then
						return pk
					end
				end
			end
		end

		-- 安全兜底：若远端成员数据尚未到达或未开平衡，直接从已同步的 inventory.perk 读取原版天赋（绝不越界查 player_mission）
		if EntityAux.has_component(unit, "inventory") then
			local inv = EntityAux.state(unit, "inventory")
			local pi = type(inv) == "table" and inv.perk or nil
			local split_on = BL.is_split_game() or BL.is_split_replay()

			if type(pi) == "number" and pi > 0 and LoadoutSettings and LoadoutSettings.perks then
				local pdef = LoadoutSettings.perks[pi]

				if type(pdef) == "table" and type(pdef.name) == "string" and (not split_on or not BL.SPLIT_PERKS[pdef.name]) then
					return pdef.name
				end
			elseif type(pi) == "string" and pi ~= "" and (not split_on or not BL.SPLIT_PERKS[pi]) then
				return pi
			end
		end

		return nil
	end

	-- 每帧检查刚出生的本机潜兵：按分槽/平衡/自定义天赋独立门控套用副武器、手雷与真实天赋标记
	local function apply_spawned_loadouts(state)
		local split_on = BL.is_split_game()
		local bal_on = BL.is_balance_game()
		local cperk_on = BL.has_custom_perks_game()
		local _, cmap = BL.get_custom_perks()

		if (not split_on and not bal_on and not cperk_on) or state.provinggrounds_seed then
			sync_member_perk("")
			sync_member_bl("")

			return
		end

		local parts = {}

		for idx, p in pairs(state.players or {}) do
			local go = p.player_go
			local ok, unit = pcall(function()
				return go and go:exists() and go:owned() and go:has("avatar_unit") and go:get("avatar_unit")
			end)

			if ok and unit and Unit.alive(unit) and EntityAux.has_component(unit, "character")
					and EntityAux.has_component(unit, "inventory") then
				local cst = EntityAux.state_master(unit, "character")
				local inv = EntityAux.state_master(unit, "inventory")

				if cst and inv and not cst.hb_bl_applied and inv.sidearm_weapon and Unit.alive(inv.sidearm_weapon) then
					cst.hb_bl_applied = true

					local pad = p.pad_number or 1
					local perk, sidearm, grenade = resolve_player_selection(pad)

					-- 确定最终生效天赋（仅在对应门控开启时放行平衡新天赋或自定义天赋）
					local raw_inv_perk = (type(inv.perk) == "table" and inv.perk.name)
						or (type(inv.perk) == "number" and inv.perk > 0 and LoadoutSettings and LoadoutSettings.perks and LoadoutSettings.perks[inv.perk] and LoadoutSettings.perks[inv.perk].name)
						or inv.perk
					local final_perk = ((bal_on or cperk_on) and perk) or raw_inv_perk or perk

					if type(final_perk) == "string" and BL.is_any_extra_perk(final_perk)
							and not BL.get_active_extra_perk_def(final_perk, bal_on, cmap) then
						final_perk = raw_inv_perk or SAFE_VANILLA_PERK
					end

					if split_on and type(final_perk) == "string" and BL.SPLIT_PERKS[final_perk] then
						final_perk = SAFE_VANILLA_PERK
					end

					cst.hb_better_perk = final_perk
					sync_member_perk(final_perk)

					-- 当选了平衡新天赋或自定义天赋时，清掉占位原版天赋（inv.perk = 0），杜绝白嫖原版激光红线
					local is_active_extra = type(final_perk) == "string" and BL.get_active_extra_perk_def(final_perk, bal_on, cmap) ~= nil

					if is_active_extra then
						if type(inv.perk) == "number" and inv.perk > 0 then
							local old_name = LoadoutSettings and LoadoutSettings.perks and LoadoutSettings.perks[inv.perk] and LoadoutSettings.perks[inv.perk].name
							local ps = old_name and type(PerkSettings) == "table" and PerkSettings[old_name]
							local em = state.entity_manager
							local inv_comp = em and em.components and em.components.inventory

							if type(ps) == "table" and type(ps.remove_master) == "function" and inv_comp then
								pcall(ps.remove_master, unit, inv_comp, inv.perk_context)
							end

							local s_inv = EntityAux.state(unit, "inventory")

							if type(ps) == "table" and type(ps.remove_slave) == "function" and inv_comp and type(s_inv) == "table" and s_inv.has_initialized_perk then
								pcall(ps.remove_slave, unit, inv_comp, s_inv.perk_context)
								s_inv.has_initialized_perk = false
							end

							inv.perk = 0
							inv.dirty = true

							if type(s_inv) == "table" then
								s_inv.perk = 0
							end
						end
					end

					-- 1) 仅开启「出击槽位拆分」时替换副武器与手雷
					if split_on then
						local sdef = BL.SIDEARM_MAP[sidearm]

						if sdef and sdef.id ~= "weapon_pistol" then
							-- 尊重用户选择：如果「军刀」独立修正参数同时开着，不要覆盖玩家自选的副武器
							cst.hellbox_saber = true
							EntityAux.queue_command_master(unit, "inventory", "set_weapon", {
								weapon_slot = "sidearm_weapon",
								weapon_path = sdef.unit_path,
								upgrade_value = 0,
								ignore_set_ammo = false,
								ignore_auto_weapon_switch = inv.current_weapon ~= inv.sidearm_weapon,
							})
						end

						local gdef = BL.GRENADE_MAP[grenade]

						if gdef and gdef.unit_path then
							EntityAux.queue_command_master(unit, "inventory", "set_grenade_path", gdef.unit_path)
						end
					end

					-- 2) 仅开启「更好的战备平衡」时通知 better_perks 执行出生级天赋初始化
					if bal_on then
						local bp = rawget(_G, "BetterPerks")

						if type(bp) == "table" and type(bp.on_unit_spawned) == "function" then
							pcall(bp.on_unit_spawned, unit, final_perk, state, p)
						end
					end

					-- 3) 话题 C：若玩家选择了自定义天赋，通知 HellBoxCustomPerks 执行出生级初始化（满备弹/手雷/护甲等）
					if cperk_on and type(final_perk) == "string" and cmap[final_perk] then
						local cp = rawget(_G, "HellBoxCustomPerks")

						if type(cp) == "table" and type(cp.on_unit_spawned) == "function" then
							pcall(cp.on_unit_spawned, unit, final_perk, state, p)
						end
					end

					log(string.format("spawn pad=%d split=%s bal=%s cperk=%s perk=%s side=%s gren=%s", pad, tostring(split_on), tostring(bal_on), tostring(cperk_on), tostring(final_perk), tostring(sidearm), tostring(grenade)))
				end

				if cst and cst.hb_better_perk then
					local pad = p.pad_number or 1
					local _, sd, gr = resolve_player_selection(pad)

					parts[#parts + 1] = string.format("%d:%s|%s|%s", idx, tostring(cst.hb_better_perk), tostring(sd), tostring(gr))
				end
			end
		end

		if #parts > 0 then
			sync_member_bl(table.concat(parts, ","))
		end
	end

	-- 拦截 InventoryComponent.set_loadout：选了平衡新天赋或自定义天赋时，立即屏蔽占位原版天赋（inv.perk = 0）
	local function hook_inventory_perk()
		local ic = rawget(_G, "InventoryComponent")

		if type(ic) ~= "table" or type(ic.set_loadout) ~= "function" or rawget(ic, "_hb_bl_perk") then
			return
		end

		local orig = ic.set_loadout

		ic.set_loadout = function(self, unit, ctx, loadout_data, loadout_override, ...)
			local res = { orig(self, unit, ctx, loadout_data, loadout_override, ...) }
			local bal_on = BL.is_balance_game()
			local cperk_on = BL.has_custom_perks_game()

			if (bal_on or cperk_on) and unit and Unit.alive(unit) and EntityAux.owned(unit)
					and type(ctx) == "table" and type(ctx.state) == "table" then
				local boot = rawget(_G, "Boot")
				local st = boot and boot.state_machine and boot.state_machine:get_current_state()

				if not (type(st) == "table" and st.provinggrounds_seed) then
					local pad = type(loadout_data) == "table" and loadout_data.pad_number

					if pad == nil and type(st) == "table" and type(st.players) == "table" then
						for _, p in pairs(st.players) do
							local go = p.player_go
							local ok, av = pcall(function()
								return go and go:exists() and go:owned() and go:has("avatar_unit") and go:get("avatar_unit")
							end)

							if ok and av == unit then
								pad = p.pad_number or 1

								break
							end
						end
					end

					if pad ~= nil then
						local want_perk = resolve_player_selection(pad)
						local _, cmap = BL.get_custom_perks()

						if want_perk and BL.get_active_extra_perk_def(want_perk, bal_on, cmap) then
							local inv = ctx.state

							if type(inv.perk) == "number" and inv.perk > 0 then
								local old_name = LoadoutSettings and LoadoutSettings.perks and LoadoutSettings.perks[inv.perk] and LoadoutSettings.perks[inv.perk].name
								local ps = old_name and type(PerkSettings) == "table" and PerkSettings[old_name]

								if type(ps) == "table" and type(ps.remove_master) == "function" then
									pcall(ps.remove_master, unit, self, inv.perk_context)
								end
							end

							inv.perk = 0
							inv.dirty = true
						end
					end
				end
			end

			return unpack(res)
		end
		ic._hb_bl_perk = true
	end

	local function tick()
		hook_localization()
		hook_menu()
		hook_inventory_perk()

		local boot = rawget(_G, "Boot")
		local sm = type(boot) == "table" and boot.state_machine

		if sm and sm:get_current_state_name() == "game" then
			local st = sm:get_current_state()

			if type(st) == "table" then
				apply_spawned_loadouts(st)
			end
		end
	end

	local wm = rawget(_G, "WorldManager")

	if type(wm) == "table" and type(wm.update) == "function" and not rawget(wm, "_hb_better_loadout") then
		local orig = wm.update

		wm.update = function(self, dt, ...)
			local ok, err = pcall(tick)

			if not ok then
				log("tick err: " .. tostring(err))
			end

			return orig(self, dt, ...)
		end
		wm._hb_better_loadout = true
	end
end
