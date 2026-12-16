-- =============================================================================
-- HellBox NetPlay — HD1 原版回放端（"假装房主，游戏当队友"）
-- 读取任务 C 录制的 .nrec (v1) 二进制文件，通过纯 Lua VirtualGameSession 与
-- 原版 network_router.receiver 驱动 slave/predictor 渲染，支持进度条前后跳转。
-- 未放置 %APPDATA%\Arrowhead\Helldivers\hellbox\netplay.txt 时完全休眠。
-- =============================================================================

-- 2026-12-03 整理：以前这里是「已经加载过就 return」。本文件是拼进 character_state_machine 中间的（build.PATCHES），
-- 这段脚本要是被执行第二次，顶层 return 会让整段到此为止，排在后面的 40 多个 HellBox 模块全被跳过。改成只跳过本文件自己。
if not _G._HELLBOX_NETPLAY_LOADED then
_G._HELLBOX_NETPLAY_LOADED = true

do
	local raw_type = rawget(_G, "ORIGINAL_TYPE") or type
	local sbyte = string.byte
	local ssub = string.sub
	local schar = string.char
	local sfind = string.find
	local sformat = string.format
	local sgsub = string.gsub
	local smatch = string.match
	local floor = math.floor
	local ceil = math.ceil
	local abs = math.abs
	local ldexp = math.ldexp
	local mmin = math.min
	local mmax = math.max
	local tconcat = table.concat
	local tsort = table.sort
	local tinsert = table.insert
	local tremove = table.remove
	local pairs = pairs
	local ipairs = ipairs
	local next = next
	local pcall = pcall
	local tostring = tostring
	local tonumber = tonumber
	local unpack_fn = unpack or table.unpack

	-- =========================================================================
	-- 配置与常量（均标明【源码】或【暂定】）
	-- =========================================================================
	local CFG = {
		FORMAT_VERSION = 1, -- 【源码】C-netrec/delivery/format.md
		INVALID_GO_ID = 65535, -- 【源码】foundation/lua/util/network_util.lua:1
		CHUNK_BYTES = 65536, -- 【暂定】64KB 分块读取缓冲，避免 jit.off() 下一次载入巨表
		TRIGGER_POLL_INTERVAL = 0.5, -- 【暂定】飞船大厅轮询 netplay.txt 间隔（秒）
		CMD_POLL_INTERVAL = 1.0, -- 【暂定】局内轮询 netplay-cmd.txt 间隔（秒）
		MAX_FRAME_DT = 0.1, -- 【暂定】单帧推进时钟上限（秒），防加载卡顿跳秒
		MAX_RECORDS_PER_FRAME = 8000, -- 【暂定】单帧最多消费记录条数，防高倍速卡死
		MISSION_START_MAX_WAIT = 1.5, -- 【暂定】加载界面资源就绪后的最长等待秒数
		FADE_IN_DURATION = 0.5, -- 【暂定】观战首帧淡入时间（秒）
		HIDE_Z = -500, -- 【暂定】关卡实体"藏不删"移出视野的地下 Z 坐标
		CAMERA_DEFAULT_Z = 20, -- 【源码】lua__states__state_game.lua:2233 (IS_PSVITA and 12 or 20)
		CAMERA_VITA_Z = 12, -- 【源码】lua__states__state_game.lua:2233
		SPEED_STEPS = { 0.25, 0.5, 1.0, 2.0, 4.0 }, -- 【暂定】倍速档位
		SPEED_DEFAULT_IDX = 3, -- 【暂定】默认 1.0x
		SPEED_MIN = 0.1, -- 【暂定】命令文件允许的最低倍速
		SPEED_MAX = 8.0, -- 【暂定】命令文件允许的最高倍速
		SEEK_STEP_SMALL_MS = 10000, -- 【暂定】方向键左/右、小键盘 4/6 前后跳 10 秒
		SEEK_STEP_LARGE_MS = 60000, -- 【暂定】方向键上/下、小键盘 1/3 前后跳 60 秒
		WRECK_RECOVERY_MODE = "clone", -- 【暂定】"clone" 原地克隆恢复单向变化/残骸关卡物件（失败自动降级），"keep_intact" 屏蔽残骸流事件保持完好
		DEAD_SEEK_MODE = "corpse", -- 【暂定】"corpse" 拖进度后静默呈倒地尸体（首选），"hide" 隐藏已死实体等销毁记录再删（退路）
		DEAD_SEEK_NUDGE_FRAMES = 4, -- 【暂定】暂停态 Seek 同步已死实体后给 4 帧短步进推进倒地/布娃娃动画
		DEAD_SEEK_NUDGE_DT = 0.033, -- 【暂定】尸体微步进单帧 dt（秒）
		SEEK_ALIVE_HP_SENTINEL = 0.0625, -- 拖进度新建的已死敌人先用这个血量按活的建（二进制精确值，便于识别）
		-- 拖进度时新建的、已经死了的敌人怎么处理："hide" 直接藏起来（默认，用户 2026-11-28 同意）；
		-- "replay_kill" 先按活的建、过几帧推真实血量让原版重演一次死亡（07cdaeb，未实测）
		SEEK_NEW_DEAD_MODE = "hide",
		DEFERRED_KILL_FRAMES = 3, -- 【暂定】按活的建好后过几帧再推真实血量
		DEFERRED_KILL_NUDGE_FRAMES = 24, -- 【暂定】推真实血量后静音 + 暂停时微步进的帧数（让倒地动作播完）
		LIVE_SCRUB = false, -- 【暂定】拖动进度条时是否实时 Seek（默认 false：仅画虚影松手才 Seek）
		LIVE_SCRUB_INTERVAL = 0.25, -- 【暂定】LIVE_SCRUB 开启时的节流间隔（秒）
		BAR_HIDE_DELAY = 2.0, -- 【暂定】鼠标不动自动收起进度条秒数（收成细黄条并隐藏鼠标指针）
		BAR_MOUSE_MOVE_PX = 1.5, -- 【暂定】判定鼠标移动的最小像素位移阈值
		BAR_DESIGN_W = 1280, -- 【源码】lua__gui__hd_gui.lua:16-19（design_resolution.width）
		BAR_DESIGN_H = 720, -- 【源码】lua__gui__hd_gui.lua:16-19（design_resolution.height）
		BAR_WIDTH_RATIO = 0.70, -- 【暂定】进度条宽度占屏幕宽度比例
		BAR_BOTTOM_MARGIN_DESIGN = 6, -- 【暂定】进度条离屏幕底边距离（1280×720 设计像素，按屏幕尺寸定位，不靠 HUD 位置算）
		BAR_HEIGHT_DESIGN = 40, -- 【暂定】展开态进度条高度（1280×720 设计像素，外框顶边 6+40+1=47 < 原版面板框底 53，塞进状态栏下方空隙）
		BAR_SLIM_Y_DESIGN = 12, -- 【暂定】收起态细黄条离屏幕底边距离（1280×720 设计像素，与展开态同处屏幕最下方）
		BAR_SLIM_HEIGHT_PX = 4, -- 【暂定】收起态细黄条高度（像素）
		BAR_FONT_SIZE = 17, -- 【暂定】进度条字号（设计像素，压低于 body_large 默认 22 以适配 40 高底栏；【源码】lua__settings__font_settings.lua:77）
		SCAN_INIT_BUDGET_SEC = 0.12, -- 【暂定】进局初始化时强度扫描预算（秒）
		SCAN_FRAME_BUDGET_SEC = 0.006, -- 【暂定】未扫完时每帧增量扫描预算（秒）
		INTENSITY_W_KILL = 3.0, -- 【暂定】战斗强度权重：杀怪
		INTENSITY_W_STRATAGEM = 2.0, -- 【暂定】战斗强度权重：叫战备
		INTENSITY_W_FIRE = 0.2, -- 【暂定】战斗强度权重：开火
		AUTOFIRE_TICK_MS = 160, -- 【暂定】全自动持续开火计次节流间隔（毫秒）
		COLOR_YELLOW = { 255, 255, 190, 17 }, -- 【源码】lua__settings__hud_settings.lua:47,58,68 / lua__managers__mission_manager.lua:568
		COLOR_BG = { 166, 0, 0, 0 }, -- 【暂定】65% 不透明深黑底板
		COLOR_UNPLAYED = { 90, 200, 200, 200 }, -- 【暂定】未播放波形（白色约 35% 不透明）
		COLOR_MARK_DEATH = { 255, 229, 72, 77 }, -- 【暂定】关键时刻：潜兵死亡（红）
		COLOR_MARK_OBJECTIVE = { 255, 111, 207, 111 }, -- 【暂定】关键时刻：任务完成（绿）
		COLOR_MARK_REINFORCE = { 255, 90, 160, 255 }, -- 【暂定】关键时刻：叫增援（蓝）
		COLOR_MARK_EXTRACT = { 255, 255, 255, 255 }, -- 【暂定】关键时刻：撤离开始（白）
		MENU_STATE_INVALID = 0, -- 【源码】lua__states__state_menu.lua:139
		MENU_STATE_HOST_IN_CAMPAIGN = 6, -- 【源码】lua__states__state_menu.lua:145
		HUD_LAYER = 950, -- 【暂定】回放进度条图层（高于 FadeManager 900，暂停/淡出仍可见）
		CLIENT_G_REPLAY_REV = 1, -- 【暂定】任务 G 客机录像回放支持版本标记
		OBJ_OFFLINE_CLUSTER_LID_GAP = 4, -- 【暂定】离线无引擎 Unit.level 时，同类型摧毁目标按相邻 identifier 差值聚类上限
		SEEK_OBJ_BANNER_SUPPRESS_FRAMES = 1, -- 【暂定】Seek 落地当帧静默 MissionManager 完成横幅的帧数，防延迟读字段误弹
		POLISH_J_REV = 1, -- 【暂定】任务 J 版本标记
		VANILLA_MAX_PLAYERS = 4, -- 【源码】lua__states__state_game.lua:402
		MP8_MAX_PLAYERS = 13, -- 【源码】mod/eight_players.py（已拓展至 13 人）
		HUD_MARGIN_Y = 54, -- 【源码】lua__settings__hud_settings_default.lua:8（加载界面名牌底边）
		HUD_MINIMIZED_H = 35, -- 【源码】lua__settings__hud_settings_default.lua:146（加载界面名牌高度）
		MP8_REPLAY_REV = 1, -- 【暂定】任务 I 5～8 人回放适配标记
		CAM_SNAP_MIN_DT = 0.001, -- 【暂定】换人/首帧/拖进度后镜头一帧到位计算 1/dt 的 dt 下限（秒）
		REPLAY_CAM_FOLLOW_MUL = 1, -- 【用户 2026-12-12】回放跟随镜头恢复原版 1x（原版 follow_position_interp=0.6，【源码】lua__managers__camera_manager.lua:47；此前 2x 会把 look_ahead 甩动放大 2 倍致头晕）
		SHARED_VANILLA_MAX_SPAN = 38, -- 【暂定】公共视角复用原版 saved_targets 允许的最大目标跨度（米），超限则过滤防拉去荒野
		SHARED_SPLIT_NEAR_SPAN = 26, -- 【暂定】全员分屏时纳入锚点（默认录像者/1号位）同屏的队友半径（米）
		SHARED_ZOOM_MIN_SPAN = 18, -- 【暂定】公共视角开始轻度拉高镜头的起始跨度（米，以内保持原版 17m）
		SHARED_ZOOM_MAX_SPAN = 36, -- 【暂定】公共视角动态拉高镜头对应的上限跨度（米）
		SHARED_ZOOM_BASE_DIST = 17, -- 【源码】lua__managers__camera_manager.lua:33-34（PC 原版 min/max_follow_distance=17）
		SHARED_ZOOM_MAX_DIST = 28, -- 【暂定】全员分屏近距抱团时公共视角允许动态拉高的最大 follow_distance（米）
		SHARED_ZOOM_INTERP = 4.0, -- 【暂定】公共视角动态镜头高度平滑速率（1/秒）
		PLAY_ICON_FADE_SEC = 0.25, -- 【暂定】中央播放/暂停大图标线性淡入淡出时长（秒）
		PLAY_ICON_BOX_DESIGN = 76, -- 【暂定】中央播放/暂停大图标底板边长（1280×720 设计像素）
		PLAY_ICON_SIZE_DESIGN = 40, -- 【暂定】中央播放/暂停大图标图形边长（1280×720 设计像素）
		PLAY_ICON_PANEL_ALPHA = 110, -- 【暂定】中央播放/暂停大图标底板最大透明度
		PLAY_ICON_ALPHA = 190, -- 【暂定】中央播放/暂停大图标图形最大透明度（半透明游戏黄）
		PLAY_ICON_LAYER_OFFSET = 20, -- 【暂定】中央播放/暂停大图标相对 HUD_LAYER 的图层偏移
		ESC_EXIT_CONFIRM_SEC = 3, -- 【暂定】第一下 ESC 后等待第二下确认退出的秒数
		TOAST_GAP_DESIGN = 14, -- 【暂定】屏幕提示与下方基准顶边的间距（1280×720 设计像素）
		TOAST_PANEL_ALPHA = 200, -- 【暂定】屏幕提示底板透明度
		TOAST_PAD_X_DESIGN = 12, -- 【暂定】屏幕提示水平内边距（1280×720 设计像素）
		TOAST_PAD_Y_DESIGN = 6, -- 【暂定】屏幕提示垂直内边距（1280×720 设计像素）
		TOAST_LAYER_OFFSET = 30, -- 【暂定】屏幕提示相对 HUD_LAYER 的图层偏移
		HUD_PANEL_NORMAL_H = 76, -- 【源码】lua__settings__hud_settings_default.lua:151（normal 玩家状态栏高度）
		HUD_PANEL_ROW2_Y_DESIGN = 181, -- 【源码】mod/src/hellbox_8p.lua:25,398（8 人 rows 第二排底边：54+76+29+6+16）
		HUD_PANEL_BORDER_Y = 1, -- 【源码】lua__hud__hud.lua:892,897（basicbox_01 上下外框各 1 像素）
		TOAST_TOGGLE_SEC = 3, -- 【暂定】开灯与隐藏界面切换提示时长（秒）
		LIGHT_ENV_NAME = "day", -- 【源码】lua__settings__difficulty_settings.lua:138（time_of_day_lookup 四时段之一）
		LIGHT_BLEND_WEIGHT = 1, -- 【源码】lua__utility__generated_level.lua:2021 / lua__tutorial__tutorial_stage_state_machine.lua:228
		CHAT_HISTORY_MAX = 100, -- 【源码】lua__widgets__text_chat.lua:20（var_0_19 = 100，原版聊天记录条数上限）
		CHAT_COLOR_MUL = 1.4, -- 【源码】lua__widgets__text_chat.lua:16,581-585（var_0_15 = 1.4，原版玩家颜色提亮系数）
		CHAT_EXPIRED_OFFSET_SEC = 10, -- 【暂定】Seek 重建历史消息时 time_stamp 相对 GAME_TIME 的回退秒数（大于原版 5s+0.25s 淡出期，【源码】lua__widgets__text_chat.lua:3-4）
		START_HINT_SEC = 6, -- 【暂定】进回放淡入后按键说明提示时长（秒）
	}

	-- RPC 目标模式（与 netrec.lua / foundation__lua__network__network_router.lua 一致）
	local TMODE = {
		ALL = 0, -- 【源码】foundation__lua__network__network_router.lua
		OTHERS = 1,
		OTHERS_EXCEPT = 2,
		TO = 3,
		SPECIFIED = 4,
		RECEIVED = 5,
	}

	-- 客机录像中允许放行的 direction=0 / TMODE.TO 从机状态同步回复白名单
	-- （这些 RPC 既会广播也会按需单发回复队友请求，且均在目标从机上生效；回放端会按对象/槽位值去重）
	-- 【源码】inventory_component.lua:955,966; character/enemy_component.lua:game_object_sync_done;
	--         extract_beacon_component.lua:393; objective_interact/carry/fortify_object_component.lua
	local CLIENT_DIR0_TO_ALLOW = {
		rpc_stratagem_info = true,
		rpc_grenade_info = true,
		rpc_animation_state = true,
		rpc_extraction_countdown = true,
		rpc_on_mission_state_changed = true,
		rpc_update_objectve = true,
		rpc_update_autodrop_time_left = true,
	}

	-- 客机录像中已知仅操作 master 或仅房主执行的 RPC（回放端全从机且非房主，执行必为空操作，直接静默跳过并计数）
	-- 【源码】逐条核对 lua__components__*.lua 与 lua__states__state_game.lua 全部 RPC 处理函数
	local CLIENT_MASTER_ONLY_RPCS = {
		rpc_on_patrol_alert = true,
		rpc_on_add_group_members = true,
		rpc_on_patrol_info = true,
		rpc_on_encounter_alarm = true,
		rpc_make_lz = true,
		rpc_extract_avatar_enter = true,
		rpc_on_exit_interact = true,
		rpc_on_interact_acknowledge = true,
		rpc_give_weapon = true,
		rpc_give_backpack = true,
		rpc_give_ammunition = true,
		rpc_give_stratagem = true,
		rpc_ammo_backpack_used = true,
		rpc_firearm_reload_assisted_done = true,
		rpc_on_enter_seat = true,
		rpc_on_exit_seat = true,
		rpc_on_exit_seat_blocked = true,
		rpc_on_enter_dialogue = true,
		rpc_on_exit_dialogue = true,
		rpc_on_fast_forward_dialogue = true,
		rpc_on_next_dialogue = true,
		rpc_arm_explosive = true,
		rpc_stratagems_disabled_area_changed = true,
		rpc_stationary_new_controller_unit = true,
		rpc_set_seat_locked = true,
	}

	local REC = {
		DICT_ADD = 0x01, -- 【源码】C-netrec/delivery/format.md
		FRAME = 0x02,
		GO_CREATE = 0x03,
		GO_UPDATE = 0x04,
		GO_DESTROY = 0x05,
		GO_MIGRATE = 0x06,
		RPC = 0x07,
		KEYFRAME = 0x08,
		PLAYER_META = 0x09,
		HB_STATE = 0x0A,
		FOOTER = 0xFF,
	}

	local VTYPE = {
		NIL = 0x00, -- 【源码】C-netrec/delivery/format.md
		FALSE = 0x01,
		TRUE = 0x02,
		INT = 0x03,
		UINT32 = 0x04,
		F32 = 0x05,
		F64 = 0x06,
		STR = 0x07,
		VEC3 = 0x08,
		QUAT = 0x09,
		VEC2 = 0x0A,
		ARRAY = 0x0B,
		INLINE_STR = 0x0C,
		GOID = 0x0D,
	}

	-- =========================================================================
	-- 全量 128 条 RPC 分类表（对照 lua__generated__network_messages.lua）
	--   "state"           : 状态类，正常播分发，Seek 快进区间内追踪并在结束时补发
	--   "state_live_only" : 信息型状态类，正常播分发，Seek 快进区间跳过防刷屏
	--   "mission_done"    : 任务结束信号，截获以展示结果但不踢去结算页
	--   "oneshot"         : 一次性特效/音效/动作，正常播分发，Seek 快进区间跳过
	--   "block"           : 握手/仅房主仲裁/存档副作用/飞船专用，全程屏蔽
	-- =========================================================================
	local RPC_CLASS = {
		-- A1: 状态类（关键帧 Section 2 覆盖 + 快进覆写，12 条）
		rpc_stratagem_info = "state",
		rpc_grenade_info = "state",
		rpc_on_mission_state_changed = "state",
		rpc_animation_state = "state",
		rpc_extraction_countdown = "state",
		rpc_update_objectve = "state",
		rpc_update_autodrop_time_left = "state",
		rpc_patrol_positions = "state",
		rpc_sync_deleted_level_entity = "state",
		rpc_sync_found_hidden_objectives = "state",
		rpc_set_time_elapsed = "state",
		rpc_on_spawn_position_info = "state",

		-- A2: 状态类（快进区间按目标合并/抵消追踪，16 条）
		rpc_on_enter_seat = "state",
		rpc_on_exit_seat = "state",
		rpc_set_seat_locked = "state",
		rpc_firearm_new_owner_unit = "state",
		rpc_melee_new_owner_unit = "state",
		rpc_stationary_new_controller_unit = "state",
		rpc_make_lz = "state",
		rpc_on_add_group_members = "state",
		rpc_stratagems_disabled_area_changed = "state",
		rpc_shield_wall_create = "state",
		rpc_shield_wall_destroy = "state",
		rpc_arm_explosive = "state",
		rpc_close_hellpod = "state",
		rpc_reset_beacon = "state",
		rpc_on_boss_activated = "state",
		rpc_on_patrol_info = "state",

		-- A3: 任务完成/失败特殊截获（1 条）
		rpc_on_mission_done = "mission_done",

		-- A4: 信息型状态类（仅正常播分发，Seek 跳过防刷屏，3 条）
		rpc_add_to_stat = "state_live_only",
		rpc_on_respawn = "state_live_only",
		rpc_text_chat = "state_live_only",

		-- B: 一次性表现/特效/音效/动画事件类（52 条）
		rpc_activate_stratagem = "oneshot",
		rpc_ammo_backpack_used = "oneshot",
		rpc_animation_event = "oneshot",
		rpc_arcweapon_hits = "oneshot",
		rpc_arcweapon_shotgun_blast = "oneshot",
		rpc_artillery = "oneshot",
		rpc_artillery_incoming = "oneshot",
		rpc_autospawn_ammo = "oneshot",
		rpc_character_communication_event = "oneshot",
		rpc_enemy_shoot_event = "oneshot",
		rpc_enemy_shoot_single = "oneshot",
		rpc_enemy_stop_shoot_event = "oneshot",
		rpc_extract_avatar_enter = "oneshot",
		rpc_firearm_fire_single = "oneshot",
		rpc_firearm_reload = "oneshot",
		rpc_firearm_reload_abort = "oneshot",
		rpc_firearm_reload_assisted_done = "oneshot",
		rpc_flow_event = "oneshot",
		rpc_flow_event_synced = "oneshot",
		rpc_give_ammunition = "oneshot",
		rpc_give_backpack = "oneshot",
		rpc_give_stratagem = "oneshot",
		rpc_give_weapon = "oneshot",
		rpc_launcher_turret_fire_single = "oneshot",
		rpc_melee = "oneshot",
		rpc_melee_special = "oneshot",
		rpc_on_encounter_alarm = "oneshot",
		rpc_on_encounter_started = "oneshot",
		rpc_on_enter_dialogue = "oneshot",
		rpc_on_exit_dialogue = "oneshot",
		rpc_on_exit_interact = "oneshot",
		rpc_on_exit_seat_blocked = "oneshot",
		rpc_on_fallthrough = "oneshot",
		rpc_on_fast_forward_dialogue = "oneshot",
		rpc_on_force_dialogue_chain = "oneshot",
		rpc_on_force_dialogue_chain_autostart = "oneshot",
		rpc_on_interact_acknowledge = "oneshot",
		rpc_on_interact_with_menu_screen = "oneshot",
		rpc_on_next_dialogue = "oneshot",
		rpc_on_patrol_alert = "oneshot",
		rpc_on_player_joining_info = "oneshot",
		rpc_on_player_leaving_info = "oneshot",
		rpc_on_shuttle_kill_tank = "oneshot",
		rpc_pattern_shoot_event = "oneshot",
		rpc_pattern_stop_shoot_event = "oneshot",
		rpc_player_revive_request = "oneshot",
		rpc_spawn_strike = "oneshot",
		rpc_spawn_strike_position = "oneshot",
		rpc_teleport_shield_in = "oneshot",
		rpc_teleport_shield_out = "oneshot",
		rpc_tesla_tower_shoot = "oneshot",
		rpc_turret_fire_single = "oneshot",

		-- C1: 仅房主仲裁/客户端请求/握手（19 条）
		rpc_add_local_player_request = "block",
		rpc_add_local_player_accepted = "block",
		rpc_add_status_request = "block",
		rpc_despawn_enemy_unit = "block",
		rpc_heal_request = "block",
		rpc_migrate_game_object = "block",
		rpc_on_client_killed_enemy = "block",
		rpc_on_damage_request = "block",
		rpc_on_game_object_sync_received = "block",
		rpc_on_interact = "block",
		rpc_on_request_session_status = "block",
		rpc_on_session_status = "block",
		rpc_on_want_to_exit_seat = "block",
		rpc_request_extraction_countdown = "block",
		rpc_request_grenade_info = "block",
		rpc_request_stratagem_info = "block",
		rpc_set_hitpoints_request = "block",
		rpc_set_shieldpoints_request = "block",
		rpc_spawn_enemy_unit_request = "block",

		-- C2: 存档/在线状态/语音/踢人副作用（4 条）
		rpc_join_voice_room = "block",
		rpc_on_kicked = "block",
		rpc_on_lobby_data_changed = "block",
		rpc_on_standing_change = "block",

		-- C3: 飞船大厅/选关/结算专用（21 条）
		rpc_on_campaign_event = "block",
		rpc_on_galcamp_planet_info = "block",
		rpc_on_host_galcamp_selection = "block",
		rpc_on_host_info = "block",
		rpc_on_join_accepted = "block",
		rpc_on_join_denied = "block",
		rpc_on_join_request = "block",
		rpc_on_join_session_denied = "block",
		rpc_on_join_session_request = "block",
		rpc_on_menu_state_changed = "block",
		rpc_on_mission_end_done = "block",
		rpc_on_mission_info = "block",
		rpc_on_mission_loaded = "block",
		rpc_on_mission_selected = "block",
		rpc_on_mission_start = "block",
		rpc_on_mission_suggested = "block",
		rpc_on_mission_suggestion = "block",
		rpc_on_request_event_mission_info = "block",
		rpc_on_request_galcamp_info = "block",
		rpc_on_request_mission_info = "block",
		rpc_on_request_mission_loaded = "block",
	}

	local function classify_rpc(name)
		return RPC_CLASS[name] or "oneshot"
	end

	-- =========================================================================
	-- 第一部分：纯 Lua 核心层（零引擎 API 依赖，可直接用 luajit.exe 离线自检）
	-- =========================================================================

	-- 影值深拷贝（绝不保存 Bitsquid 临时 userdata）
	local function clone_shadow(v)
		local tv = raw_type(v)
		if tv ~= "table" then
			return v
		end
		local nt = v._nt
		if nt == "v3" then
			return { _nt = "v3", x = v.x, y = v.y, z = v.z }
		elseif nt == "q" then
			return { _nt = "q", x = v.x, y = v.y, z = v.z, w = v.w }
		elseif nt == "v2" then
			return { _nt = "v2", x = v.x, y = v.y }
		end
		local out = {}
		for i = 1, #v do
			out[i] = clone_shadow(v[i])
		end
		return out
	end

	local function clone_fields(fields)
		local out = {}
		for k, v in pairs(fields) do
			out[k] = clone_shadow(v)
		end
		return out
	end

	local function shadow_equal(a, b)
		if a == b then
			return true
		end
		local ta, tb = raw_type(a), raw_type(b)
		if ta ~= tb then
			return false
		end
		if ta == "number" then
			if a ~= a and b ~= b then
				return true
			end
			return false
		end
		if ta ~= "table" then
			return false
		end
		if a._nt ~= b._nt then
			return false
		end
		if a._nt == "v3" then
			return a.x == b.x and a.y == b.y and a.z == b.z
		elseif a._nt == "q" then
			return a.x == b.x and a.y == b.y and a.z == b.z and a.w == b.w
		elseif a._nt == "v2" then
			return a.x == b.x and a.y == b.y
		end
		if #a ~= #b then
			return false
		end
		for i = 1, #a do
			if not shadow_equal(a[i], b[i]) then
				return false
			end
		end
		return true
	end

	-- IEEE-754 小端浮点解码（纯 Lua，兼容无 FFI 环境）
	local function decode_f32le(b1, b2, b3, b4)
		local sign = (b4 >= 128) and -1 or 1
		local exp = (b4 % 128) * 2 + floor(b3 / 128)
		local mant = (b3 % 128) * 65536 + b2 * 256 + b1
		if exp == 0 then
			if mant == 0 then
				return sign == -1 and -0.0 or 0.0
			end
			return sign * ldexp(mant, -149)
		elseif exp == 255 then
			if mant == 0 then
				return sign * math.huge
			end
			return 0 / 0
		end
		return sign * ldexp(mant + 8388608, exp - 150)
	end

	local function decode_f64le(b1, b2, b3, b4, b5, b6, b7, b8)
		local sign = (b8 >= 128) and -1 or 1
		local exp = (b8 % 128) * 16 + floor(b7 / 16)
		local mant = ((((((b7 % 16) * 256 + b6) * 256 + b5) * 256 + b4) * 256 + b3) * 256 + b2) * 256 + b1
		if exp == 0 then
			if mant == 0 then
				return sign == -1 and -0.0 or 0.0
			end
			return sign * ldexp(mant, -1074)
		elseif exp == 2047 then
			if mant == 0 then
				return sign * math.huge
			end
			return 0 / 0
		end
		return sign * ldexp(mant + 4503599627370496, exp - 1075)
	end

	-- -------------------------------------------------------------------------
	-- 分块二进制阅读器（NrecStream）
	-- 支持文件句柄（64KB 分块）或内存字节串，支持 O(1) seek
	-- -------------------------------------------------------------------------
	local NrecStream = {}
	NrecStream.__index = NrecStream

	function NrecStream.from_file(path)
		local fh, err = io.open(path, "rb")
		if not fh then
			return nil, "无法打开文件: " .. tostring(err)
		end
		local size = fh:seek("end")
		fh:seek("set", 0)
		return setmetatable({
			fh = fh,
			size = size or 0,
			buf = "",
			buf_len = 0,
			pos = 1, -- 1-based 当前在 buf 中的位置
			buf_start = 0, -- buf[1] 对应的文件绝对偏移
			eof_hit = false,
		}, NrecStream)
	end

	function NrecStream.from_string(data)
		return setmetatable({
			fh = nil,
			size = #data,
			buf = data,
			buf_len = #data,
			pos = 1,
			buf_start = 0,
			eof_hit = true,
		}, NrecStream)
	end

	function NrecStream:close()
		if self.fh then
			pcall(self.fh.close, self.fh)
			self.fh = nil
		end
	end

	function NrecStream:tell()
		return self.buf_start + (self.pos - 1)
	end

	function NrecStream:seek(offset)
		if offset < 0 then offset = 0 end
		if offset > self.size then offset = self.size end
		-- 若目标偏移已在当前块内，直接移动游标，免磁盘 I/O
		if offset >= self.buf_start and offset <= self.buf_start + self.buf_len then
			self.pos = (offset - self.buf_start) + 1
			return true
		end
		if not self.fh then
			self.pos = offset + 1
			return true
		end
		local ok, err = self.fh:seek("set", offset)
		if not ok then
			return nil, err
		end
		self.buf = ""
		self.buf_len = 0
		self.pos = 1
		self.buf_start = offset
		self.eof_hit = false
		return true
	end

	function NrecStream:ensure(need)
		local avail = self.buf_len - self.pos + 1
		if avail >= need then
			return true
		end
		if not self.fh or self.eof_hit then
			return false
		end
		local tail = avail > 0 and ssub(self.buf, self.pos) or ""
		local new_start = self.buf_start + (self.pos - 1)
		local to_read = CFG.CHUNK_BYTES
		if need - avail > to_read then
			to_read = need - avail
		end
		local chunk = self.fh:read(to_read)
		if not chunk or #chunk == 0 then
			self.eof_hit = true
			self.buf = tail
			self.buf_len = #tail
			self.pos = 1
			self.buf_start = new_start
			return self.buf_len >= need
		end
		if #chunk < to_read then
			self.eof_hit = true
		end
		self.buf = tail .. chunk
		self.buf_len = #self.buf
		self.pos = 1
		self.buf_start = new_start
		return self.buf_len >= need
	end

	function NrecStream:skip(n)
		if n <= 0 then return true end
		local avail = self.buf_len - self.pos + 1
		if avail >= n then
			self.pos = self.pos + n
			return true
		end
		return self:seek(self:tell() + n)
	end

	function NrecStream:read_bytes(n)
		if n == 0 then return "" end
		if not self:ensure(n) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + n
		return ssub(self.buf, p, p + n - 1)
	end

	function NrecStream:read_u8()
		if not self:ensure(1) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 1
		return sbyte(self.buf, p)
	end

	function NrecStream:read_u16le()
		if not self:ensure(2) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 2
		local b1, b2 = sbyte(self.buf, p, p + 1)
		return b1 + b2 * 256
	end

	function NrecStream:read_u32le()
		if not self:ensure(4) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 4
		local b1, b2, b3, b4 = sbyte(self.buf, p, p + 3)
		return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	end

	function NrecStream:read_u64le()
		if not self:ensure(8) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 8
		local b1, b2, b3, b4, b5, b6, b7, b8 = sbyte(self.buf, p, p + 7)
		local lo = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
		local hi = b5 + b6 * 256 + b7 * 65536 + b8 * 16777216
		return lo + hi * 4294967296
	end

	function NrecStream:read_f32le()
		if not self:ensure(4) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 4
		local b1, b2, b3, b4 = sbyte(self.buf, p, p + 3)
		return decode_f32le(b1, b2, b3, b4)
	end

	function NrecStream:read_f64le()
		if not self:ensure(8) then
			return nil, "unexpected EOF"
		end
		local p = self.pos
		self.pos = p + 8
		local b1, b2, b3, b4, b5, b6, b7, b8 = sbyte(self.buf, p, p + 7)
		return decode_f64le(b1, b2, b3, b4, b5, b6, b7, b8)
	end

	function NrecStream:read_uvarint()
		local res = 0
		local mult = 1
		for _ = 1, 10 do
			local b = self:read_u8()
			if not b then
				return nil, "unexpected EOF in uvarint"
			end
			if b < 128 then
				return res + b * mult
			end
			res = res + (b - 128) * mult
			mult = mult * 128
		end
		return nil, "uvarint overflow"
	end

	function NrecStream:read_svarint()
		local u, err = self:read_uvarint()
		if not u then
			return nil, err
		end
		if u % 2 == 0 then
			return u / 2
		end
		return -((u + 1) / 2)
	end

	function NrecStream:read_raw_str()
		local n, err = self:read_uvarint()
		if not n then
			return nil, err
		end
		return self:read_bytes(n)
	end

	function NrecStream:read_str_id(dict)
		local sid, err = self:read_uvarint()
		if not sid then
			return nil, err
		end
		if sid == 0 then
			return ""
		end
		return dict[sid] or ""
	end

	function NrecStream:read_value(dict)
		local vt, err = self:read_u8()
		if not vt then
			return nil, err
		end
		if vt == VTYPE.NIL then
			return nil, nil
		elseif vt == VTYPE.FALSE then
			return false, nil
		elseif vt == VTYPE.TRUE then
			return true, nil
		elseif vt == VTYPE.INT then
			return self:read_svarint()
		elseif vt == VTYPE.UINT32 or vt == VTYPE.GOID then
			return self:read_uvarint()
		elseif vt == VTYPE.F32 then
			return self:read_f32le()
		elseif vt == VTYPE.F64 then
			return self:read_f64le()
		elseif vt == VTYPE.STR then
			return self:read_str_id(dict)
		elseif vt == VTYPE.INLINE_STR then
			return self:read_raw_str()
		elseif vt == VTYPE.VEC3 then
			local x, e1 = self:read_f32le()
			if not x then return nil, e1 end
			local y, e2 = self:read_f32le()
			if not y then return nil, e2 end
			local z, e3 = self:read_f32le()
			if not z then return nil, e3 end
			return { _nt = "v3", x = x, y = y, z = z }, nil
		elseif vt == VTYPE.QUAT then
			local x, e1 = self:read_f32le()
			if not x then return nil, e1 end
			local y, e2 = self:read_f32le()
			if not y then return nil, e2 end
			local z, e3 = self:read_f32le()
			if not z then return nil, e3 end
			local w, e4 = self:read_f32le()
			if not w then return nil, e4 end
			return { _nt = "q", x = x, y = y, z = z, w = w }, nil
		elseif vt == VTYPE.VEC2 then
			local x, e1 = self:read_f32le()
			if not x then return nil, e1 end
			local y, e2 = self:read_f32le()
			if not y then return nil, e2 end
			return { _nt = "v2", x = x, y = y }, nil
		elseif vt == VTYPE.ARRAY then
			local cnt, ec = self:read_uvarint()
			if not cnt then return nil, ec end
			local arr = {}
			for i = 1, cnt do
				local elem, ee = self:read_value(dict)
				if ee then return nil, ee end
				arr[i] = elem
			end
			return arr, nil
		end
		return nil, "unknown vtype: " .. tostring(vt)
	end

	-- 快速零分配跳过字段值（供 IntensityScanner 跳过非关注字段如 position/rotation）
	function NrecStream:skip_value()
		local vt, err = self:read_u8()
		if not vt then return nil, err end
		if vt == VTYPE.NIL or vt == VTYPE.FALSE or vt == VTYPE.TRUE then
			return true
		elseif vt == VTYPE.INT or vt == VTYPE.UINT32 or vt == VTYPE.GOID or vt == VTYPE.STR then
			local _, e = self:read_uvarint()
			return e == nil, e
		elseif vt == VTYPE.F32 then
			return self:skip(4)
		elseif vt == VTYPE.F64 or vt == VTYPE.VEC2 then
			return self:skip(8)
		elseif vt == VTYPE.VEC3 then
			return self:skip(12)
		elseif vt == VTYPE.QUAT then
			return self:skip(16)
		elseif vt == VTYPE.INLINE_STR then
			local n, e = self:read_uvarint()
			if not n then return nil, e end
			return self:skip(n)
		elseif vt == VTYPE.ARRAY then
			local cnt, e = self:read_uvarint()
			if not cnt then return nil, e end
			for _ = 1, cnt do
				local ok, se = self:skip_value()
				if not ok then return nil, se end
			end
			return true
		end
		return nil, "unknown vtype: " .. tostring(vt)
	end

	-- -------------------------------------------------------------------------
	-- .nrec 文件解析器（NrecFile）：Header + Footer / 残档扫描 + 记录与关键帧解码
	-- -------------------------------------------------------------------------
	local NrecFile = {}
	NrecFile.__index = NrecFile

	local function parse_header(stream)
		stream:seek(0)
		local magic, err = stream:read_bytes(4)
		if not magic or magic ~= "NREC" then
			return nil, "无效魔数（非 .nrec 文件）: " .. tostring(magic or err)
		end
		local version = stream:read_u16le()
		local flags = stream:read_u16le()
		if version ~= CFG.FORMAT_VERSION then
			return nil, "不支持的 .nrec 版本: " .. tostring(version)
		end
		local body_len = stream:read_u32le()
		if not body_len then
			return nil, "文件头截断"
		end
		local body_start = stream:tell()
		local body_end = body_start + body_len

		local hdr = {}
		hdr.version = version
		hdr.flags = flags
		hdr.recorded_unix_time = stream:read_u32le()
		hdr.base_game_time = stream:read_f64le()
		hdr.sample_interval_ms = stream:read_u16le()
		hdr.keyframe_interval_ms = stream:read_u32le()
		hdr.mission_seed = stream:read_u32le()
		hdr.provinggrounds_seed = stream:read_u32le()
		hdr.planet_region = stream:read_u16le()
		hdr.planet_reward = stream:read_u32le()
		local hflags = stream:read_u8() or 0
		hdr.header_flags = hflags
		hdr.is_training = (hflags % 2) >= 1
		hdr.is_last_mission = (floor(hflags / 2) % 2) >= 1
		hdr.is_server = (floor(hflags / 4) % 2) >= 1
		hdr.hotjoined_game = (floor(hflags / 8) % 2) >= 1
		hdr.is_hb_ghost = (floor(hflags / 16) % 2) >= 1
		hdr.planet_name = stream:read_raw_str() or ""
		hdr.game_id = stream:read_raw_str() or ""
		hdr.local_peer_id = stream:read_raw_str() or ""
		hdr.host_peer_id = stream:read_raw_str() or ""
		hdr.build_game_rev = stream:read_raw_str() or ""
		hdr.build_game_hash = stream:read_raw_str() or ""
		hdr.build_engine_hash = stream:read_raw_str() or ""
		hdr.platform = stream:read_raw_str() or "win32"

		local init_cnt = stream:read_u8() or 0
		local init_players = {}
		for i = 1, init_cnt do
			local slot_index = stream:read_u8() or i
			local pflags = stream:read_u8() or 0
			local xp = stream:read_u32le() or 0
			local name = stream:read_raw_str() or ""
			local peer_id = stream:read_raw_str() or ""
			local platform = stream:read_raw_str() or ""
			init_players[i] = {
				slot_index = slot_index,
				player_flags = pflags,
				using_random_loadout = (pflags % 2) >= 1,
				owned = (floor(pflags / 2) % 2) >= 1,
				xp = xp,
				name = name,
				peer_id = peer_id,
				platform = platform,
			}
		end
		hdr.initial_players = init_players

		-- 2026-12-03 文件头末尾的扩展项（netrec.lua 写）：u8 个数 + 每项 raw_str 键 + raw_str 值；旧录像没有
		hdr.ext = {}
		local tell = stream:tell()
		if tell and tell < body_end then
			local ext_n = stream:read_u8() or 0
			for _ = 1, ext_n do
				if (stream:tell() or body_end) >= body_end then break end
				local k = stream:read_raw_str()
				local v = stream:read_raw_str()
				if raw_type(k) ~= "string" or raw_type(v) ~= "string" then break end
				hdr.ext[k] = v
			end
		end
		-- 自选任务（hellbox_start.lua 回放生成地图时读它；没有 = 照原版生成）
		hdr.hb_custom_obj = hdr.ext.hb_obj

		stream:seek(body_end)
		return hdr, body_end
	end

	local function parse_footer_at(stream, footer_offset)
		local ok, err = stream:seek(footer_offset)
		if not ok then return nil, err end
		local rtype = stream:read_u8()
		if rtype ~= REC.FOOTER then
			return nil, "Footer 记录类型不符: " .. tostring(rtype)
		end
		local plen = stream:read_uvarint()
		if not plen then return nil, "Footer 长度截断" end

		local ft = {}
		ft.total_frames = stream:read_u32le() or 0
		ft.duration_ms = stream:read_u32le() or 0
		ft.body_bytes = stream:read_u64le() or 0

		local cnt_names = {
			"dict_add", "frame", "go_create", "go_update",
			"go_destroy", "go_migrate", "rpc", "keyframe", "player_meta",
		}
		ft.counts = {}
		for i = 1, 9 do
			ft.counts[cnt_names[i]] = stream:read_u32le() or 0
		end
		ft.perf = {
			measured_frames = stream:read_u32le() or 0,
			total_ms = stream:read_f64le() or 0,
			avg_ms = stream:read_f32le() or 0,
			max_ms = stream:read_f32le() or 0,
			flushes = stream:read_u32le() or 0,
		}
		ft.end_reason = stream:read_raw_str() or ""

		local roster_cnt = stream:read_u8() or 0
		ft.roster = {}
		for i = 1, roster_cnt do
			local slot_index = stream:read_u8() or i
			local pflags = stream:read_u8() or 0
			local xp = stream:read_u32le() or 0
			local owner_peer = stream:read_raw_str() or ""
			local name = stream:read_raw_str() or ""
			local platform = stream:read_raw_str() or ""
			ft.roster[i] = {
				slot_index = slot_index,
				player_flags = pflags,
				using_random_loadout = (pflags % 2) >= 1,
				owned = (floor(pflags / 2) % 2) >= 1,
				xp = xp,
				peer_id = owner_peer,
				owner_peer = owner_peer,
				name = name,
				platform = platform,
			}
		end

		local kf_cnt = stream:read_u32le() or 0
		ft.kf_index = {}
		for i = 1, kf_cnt do
			local kidx = stream:read_u32le() or (i - 1)
			local t_ms = stream:read_u32le() or 0
			local frame = stream:read_u32le() or 0
			local foff = stream:read_u64le() or 0
			ft.kf_index[i] = {
				kf_index = kidx,
				t_ms = t_ms,
				frame = frame,
				file_offset = foff,
			}
		end

		local dict_cnt = stream:read_u32le() or 0
		ft.dict = {}
		for i = 1, dict_cnt do
			ft.dict[i] = stream:read_raw_str() or ""
		end
		return ft
	end

	-- 崩溃残档（无 NEND 尾标记）流式扫描恢复字典、关键帧索引、花名册与时长
	local function scan_truncated_body(stream, body_start, initial_players)
		stream:seek(body_start)
		local dict = {}
		local kf_index = {}
		local roster_by_slot = {}
		if initial_players then
			for i = 1, #initial_players do
				local p = initial_players[i]
				roster_by_slot[p.slot_index] = {
					slot_index = p.slot_index,
					player_flags = p.player_flags,
					using_random_loadout = p.using_random_loadout,
					owned = p.owned,
					xp = p.xp,
					peer_id = p.peer_id,
					owner_peer = p.peer_id,
					name = p.name,
					platform = p.platform,
				}
			end
		end
		local duration_ms = 0
		local total_frames = 0
		local last_valid_end = body_start

		while stream:tell() < stream.size do
			local rec_off = stream:tell()
			local rtype = stream:read_u8()
			if not rtype then break end
			local plen = stream:read_uvarint()
			if not plen then break end
			local payload_start = stream:tell()
			local payload_end = payload_start + plen
			if payload_end > stream.size then
				-- 最后一条记录在崩溃时被截断，安全丢弃
				break
			end
			if rtype == REC.FOOTER then
				last_valid_end = rec_off
				break
			elseif rtype == REC.DICT_ADD then
				local sid = stream:read_uvarint()
				local txt = stream:read_raw_str()
				if sid and txt then
					dict[sid] = txt
				end
			elseif rtype == REC.FRAME then
				local t_ms = stream:read_uvarint()
				local frame = stream:read_uvarint()
				if t_ms and t_ms > duration_ms then
					duration_ms = t_ms
				end
				if frame and frame > total_frames then
					total_frames = frame
				end
			elseif rtype == REC.KEYFRAME then
				local km = stream:read_bytes(4)
				if km == "KFRM" then
					local kidx = stream:read_uvarint() or #kf_index
					local t_ms = stream:read_uvarint() or duration_ms
					local frame = stream:read_uvarint() or total_frames
					kf_index[#kf_index + 1] = {
						kf_index = kidx,
						t_ms = t_ms,
						frame = frame,
						file_offset = rec_off,
					}
					if t_ms > duration_ms then duration_ms = t_ms end
				end
			elseif rtype == REC.PLAYER_META then
				local _gid = stream:read_uvarint()
				local slot_index = stream:read_u8()
				local pflags = stream:read_u8()
				local xp = stream:read_u32le()
				local owner_peer = stream:read_str_id(dict)
				local name = stream:read_str_id(dict)
				local platform = stream:read_str_id(dict)
				if slot_index and slot_index >= 1 and slot_index <= CFG.MP8_MAX_PLAYERS then
					roster_by_slot[slot_index] = {
						slot_index = slot_index,
						player_flags = pflags or 0,
						using_random_loadout = ((pflags or 0) % 2) >= 1,
						owned = (floor((pflags or 0) / 2) % 2) >= 1,
						xp = xp or 0,
						peer_id = owner_peer or "",
						owner_peer = owner_peer or "",
						name = name or "",
						platform = platform or "",
					}
				end
			end
			stream:seek(payload_end)
			last_valid_end = payload_end
		end

		local roster = {}
		for slot = 1, CFG.MP8_MAX_PLAYERS do
			if roster_by_slot[slot] then
				roster[#roster + 1] = roster_by_slot[slot]
			end
		end
		return dict, kf_index, roster, duration_ms, total_frames, last_valid_end
	end

	-- 清洗热加入客机录像花名册：老录制器会在槽位 1 残留本机初始占位条目，与真实槽位重复并撞房主槽位 1
	local function sanitize_roster(roster)
		if raw_type(roster) ~= "table" or #roster <= 1 then
			return roster or {}
		end
		local max_slot_for_pn = {}
		for i = 1, #roster do
			local p = roster[i]
			local peer = p.peer_id or p.owner_peer or ""
			local name = p.name or ""
			local slot = p.slot_index or i
			if peer ~= "" and name ~= "" then
				local pk = peer .. "\0" .. name
				if not max_slot_for_pn[pk] or slot > max_slot_for_pn[pk] then
					max_slot_for_pn[pk] = slot
				end
			end
		end
		local out = {}
		local seen = {}
		for i = 1, #roster do
			local p = roster[i]
			local peer = p.peer_id or p.owner_peer or ""
			local name = p.name or ""
			local slot = p.slot_index or i
			local pk = (peer ~= "" and name ~= "") and (peer .. "\0" .. name) or nil
			local is_stale_slot1 = (slot == 1 and pk ~= nil and (max_slot_for_pn[pk] or 1) > 1)
			local exact_key = tostring(slot) .. "\0" .. peer .. "\0" .. name
			if not is_stale_slot1 and not seen[exact_key] then
				seen[exact_key] = true
				out[#out + 1] = p
			end
		end
		if #out == 0 then
			return roster
		end
		tsort(out, function(a, b)
			local sa, sb = a.slot_index or 99, b.slot_index or 99
			if sa ~= sb then return sa < sb end
			return (a.name or "") < (b.name or "")
		end)
		return out
	end

	local function open_nrec_stream(stream, path_label)
		local hdr, body_start_or_err = parse_header(stream)
		if not hdr then
			stream:close()
			return nil, body_start_or_err
		end
		local body_start = body_start_or_err

		local has_footer = false
		local footer = nil
		local dict = {}
		local kf_index = {}
		local roster = {}
		local duration_ms = 0
		local total_frames = 0
		local body_end = stream.size

		if stream.size >= body_start + 16 then
			stream:seek(stream.size - 16)
			local foff = stream:read_u64le()
			local tver = stream:read_u16le()
			local _tres = stream:read_u16le()
			local tmagic = stream:read_bytes(4)
			if tmagic == "NEND" and tver == CFG.FORMAT_VERSION and foff and foff >= body_start and foff < stream.size - 16 then
				local ft, ferr = parse_footer_at(stream, foff)
				if ft then
					has_footer = true
					footer = ft
					dict = ft.dict
					kf_index = ft.kf_index
					roster = ft.roster
					duration_ms = ft.duration_ms
					total_frames = ft.total_frames
					body_end = foff
				end
			end
		end

		if not has_footer then
			dict, kf_index, roster, duration_ms, total_frames, body_end =
				scan_truncated_body(stream, body_start, hdr.initial_players)
		end

		if #roster == 0 and hdr.initial_players then
			for i = 1, #hdr.initial_players do
				roster[i] = hdr.initial_players[i]
			end
		end
		local raw_roster_count = #roster
		roster = sanitize_roster(roster)

		-- 确保 kf_index 按 t_ms 升序
		if #kf_index > 1 then
			tsort(kf_index, function(a, b)
				if a.t_ms ~= b.t_ms then return a.t_ms < b.t_ms end
				return a.file_offset < b.file_offset
			end)
		end

		stream:seek(body_start)
		return setmetatable({
			path = path_label or "",
			stream = stream,
			header = hdr,
			footer = footer,
			has_footer = has_footer,
			dict = dict,
			kf_index = kf_index,
			roster = roster,
			raw_roster_count = raw_roster_count,
			duration_ms = duration_ms,
			total_frames = total_frames,
			body_start = body_start,
			body_end = body_end,
		}, NrecFile)
	end

	function NrecFile.open(path)
		local stream, err = NrecStream.from_file(path)
		if not stream then
			return nil, err
		end
		return open_nrec_stream(stream, path)
	end

	function NrecFile.from_string(data, label)
		local stream = NrecStream.from_string(data)
		local nf, err = open_nrec_stream(stream, label or "<memory>")
		if nf then
			nf._raw_data = data
		end
		return nf, err
	end

	function NrecFile:close()
		if self.stream then
			self.stream:close()
			self.stream = nil
		end
	end

	function NrecFile:seek_to_body_start()
		return self.stream:seek(self.body_start)
	end

	function NrecFile:tell()
		return self.stream:tell()
	end

	function NrecFile:decode_keyframe_payload(payload_end)
		local s = self.stream
		local dict = self.dict
		local km = s:read_bytes(4)
		if km ~= "KFRM" then
			return nil, "关键帧魔数错误: " .. tostring(km)
		end
		local kf_index = s:read_uvarint()
		local t_ms = s:read_uvarint()
		local frame = s:read_uvarint()

		-- 部分一：存活对象全量快照
		local obj_count = s:read_uvarint() or 0
		local objects = {}
		for _ = 1, obj_count do
			local go_id = s:read_uvarint()
			local kind = s:read_u8()
			local go_type = s:read_str_id(dict)
			local owner_peer = s:read_str_id(dict)
			local fcnt = s:read_uvarint() or 0
			local fields = {}
			for _f = 1, fcnt do
				local fname = s:read_str_id(dict)
				local fval, ferr = s:read_value(dict)
				if ferr then return nil, ferr end
				fields[fname] = fval
			end
			objects[go_id] = {
				go_id = go_id,
				kind = kind,
				go_type = go_type,
				owner_peer = owner_peer,
				fields = fields,
			}
		end

		-- 部分二：中途加入补发状态
		local s2 = {
			destroyed_levels = {},
			found_hidden = {},
			stratagem_infos = {},
			grenade_infos = {},
			mission_states = {},
			anim_states = {},
			extract_countdowns = {},
			fortify_states = {},
			patrol_hud = {},
			pg_time = nil,
			respawn_pos = nil,
			camera_pos = nil,
		}

		local dl_cnt = s:read_uvarint() or 0
		for i = 1, dl_cnt do
			s2.destroyed_levels[i] = s:read_uvarint()
		end

		local fh_cnt = s:read_uvarint() or 0
		for i = 1, fh_cnt do
			s2.found_hidden[i] = s:read_uvarint()
		end

		local si_cnt = s:read_uvarint() or 0
		for i = 1, si_cnt do
			local gid = s:read_uvarint()
			local slot_i = s:read_u8()
			local sid = s:read_uvarint()
			local upg = s:read_u8()
			local cd = s:read_f32le()
			s2.stratagem_infos[i] = {
				go_id = gid, slot_index = slot_i, stratagem_id = sid,
				upgrade_value = upg, cooldown_timer = cd,
			}
		end

		local gi_cnt = s:read_uvarint() or 0
		for i = 1, gi_cnt do
			local gid = s:read_uvarint()
			local gpath = s:read_str_id(dict)
			s2.grenade_infos[i] = { go_id = gid, grenade_path = gpath }
		end

		local ms_cnt = s:read_uvarint() or 0
		for i = 1, ms_cnt do
			local gid = s:read_uvarint()
			local mstate = s:read_u8()
			s2.mission_states[i] = { go_id = gid, mission_state = mstate }
		end

		local as_cnt = s:read_uvarint() or 0
		for i = 1, as_cnt do
			local gid = s:read_uvarint()
			local astate, aerr = s:read_value(dict)
			if aerr then return nil, aerr end
			s2.anim_states[i] = { go_id = gid, anim_state = astate }
		end

		local ec_cnt = s:read_uvarint() or 0
		for i = 1, ec_cnt do
			local gid = s:read_uvarint()
			local timer = s:read_f32le()
			local total_time = s:read_f32le()
			s2.extract_countdowns[i] = { go_id = gid, timer = timer, total_time = total_time }
		end

		local fs_cnt = s:read_uvarint() or 0
		for i = 1, fs_cnt do
			local gid = s:read_uvarint()
			local wave = s:read_uvarint()
			local cap_ms = s:read_uvarint()
			local all_waves = s:read_u8()
			local autodrop = s:read_f32le()
			s2.fortify_states[i] = {
				go_id = gid,
				current_wave = wave,
				capture_time_left_ms = cap_ms,
				all_waves_spawned = (all_waves == 1),
				autodrop_time_left = autodrop,
			}
		end

		local ph_cnt = s:read_uvarint() or 0
		for i = 1, ph_cnt do
			local x = s:read_f32le()
			local y = s:read_f32le()
			local amt = s:read_uvarint()
			s2.patrol_hud[i] = { x = x, y = y, amount = amt }
		end

		local eflags = s:read_u8() or 0
		if (eflags % 2) >= 1 then
			s2.pg_time = s:read_f32le()
		end
		if (floor(eflags / 2) % 2) >= 1 then
			local rx = s:read_f32le()
			local ry = s:read_f32le()
			local rz = s:read_f32le()
			s2.respawn_pos = { _nt = "v3", x = rx, y = ry, z = rz }
		end
		if (floor(eflags / 4) % 2) >= 1 then
			local cx = s:read_f32le()
			local cy = s:read_f32le()
			local cz = s:read_f32le()
			s2.camera_pos = { _nt = "v3", x = cx, y = cy, z = cz }
		end

		s:seek(payload_end)
		return {
			kf_index = kf_index,
			t_ms = t_ms,
			frame = frame,
			objects = objects,
			s2 = s2,
			next_offset = payload_end,
		}
	end

	function NrecFile:read_keyframe_at(file_offset)
		local s = self.stream
		local ok, err = s:seek(file_offset)
		if not ok then return nil, err end
		local rtype = s:read_u8()
		if rtype ~= REC.KEYFRAME then
			return nil, "偏移处非关键帧记录: " .. tostring(rtype)
		end
		local plen = s:read_uvarint()
		if not plen then
			return nil, "关键帧长度截断"
		end
		local payload_end = s:tell() + plen
		return self:decode_keyframe_payload(payload_end)
	end

	-- 读取下一条正文记录；skip_kf 为 true 时直接跳过 KEYFRAME/PLAYER_META 负载
	function NrecFile:read_next_record(skip_kf)
		local s = self.stream
		local rec_off = s:tell()
		if rec_off >= self.body_end then
			return nil, nil
		end
		local rtype = s:read_u8()
		if not rtype or rtype == REC.FOOTER then
			return nil, nil
		end
		local plen = s:read_uvarint()
		if not plen then
			return nil, "记录长度截断"
		end
		local payload_start = s:tell()
		local payload_end = payload_start + plen
		if payload_end > self.body_end then
			return nil, nil
		end
		local dict = self.dict

		if rtype == REC.DICT_ADD then
			local sid = s:read_uvarint()
			local txt = s:read_raw_str()
			if sid and txt then
				dict[sid] = txt
			end
			s:seek(payload_end)
			return rtype, { str_id = sid, text = txt }, rec_off, payload_end
		elseif rtype == REC.FRAME then
			local t_ms = s:read_uvarint() or 0
			local frame = s:read_uvarint() or 0
			local dt_ms = s:read_uvarint() or 0
			s:seek(payload_end)
			return rtype, { t_ms = t_ms, frame = frame, dt_ms = dt_ms }, rec_off, payload_end
		elseif rtype == REC.GO_CREATE then
			local go_id = s:read_uvarint()
			local kind = s:read_u8()
			local go_type = s:read_str_id(dict)
			local owner_peer = s:read_str_id(dict)
			local fcnt = s:read_uvarint() or 0
			local fields = {}
			for _ = 1, fcnt do
				local fname = s:read_str_id(dict)
				local fval, ferr = s:read_value(dict)
				if ferr then return nil, ferr end
				fields[fname] = fval
			end
			s:seek(payload_end)
			return rtype, {
				go_id = go_id, kind = kind, go_type = go_type,
				owner_peer = owner_peer, fields = fields,
			}, rec_off, payload_end
		elseif rtype == REC.GO_UPDATE then
			local go_id = s:read_uvarint()
			local source = s:read_u8()
			local fcnt = s:read_uvarint() or 0
			local updates = {}
			for i = 1, fcnt do
				local fname = s:read_str_id(dict)
				local fval, ferr = s:read_value(dict)
				if ferr then return nil, ferr end
				updates[i] = { fname, fval }
			end
			s:seek(payload_end)
			return rtype, { go_id = go_id, source = source, updates = updates }, rec_off, payload_end
		elseif rtype == REC.GO_DESTROY then
			local go_id = s:read_uvarint()
			local destroyer_peer = s:read_str_id(dict)
			s:seek(payload_end)
			return rtype, { go_id = go_id, destroyer_peer = destroyer_peer }, rec_off, payload_end
		elseif rtype == REC.GO_MIGRATE then
			local go_id = s:read_uvarint()
			local new_owner = s:read_str_id(dict)
			local old_owner = s:read_str_id(dict)
			s:seek(payload_end)
			return rtype, { go_id = go_id, new_owner_peer = new_owner, old_owner_peer = old_owner }, rec_off, payload_end
		elseif rtype == REC.RPC then
			local direction = s:read_u8()
			local target_mode = s:read_u8()
			local sender_peer = s:read_str_id(dict)
			local rpc_name = s:read_str_id(dict)
			local tp_cnt = s:read_uvarint() or 0
			local target_peers = {}
			for i = 1, tp_cnt do
				target_peers[i] = s:read_str_id(dict)
			end
			local arg_cnt = s:read_uvarint() or 0
			local args = {}
			for i = 1, arg_cnt do
				local av, aerr = s:read_value(dict)
				if aerr then return nil, aerr end
				args[i] = av
			end
			s:seek(payload_end)
			return rtype, {
				direction = direction,
				target_mode = target_mode,
				sender_peer = sender_peer,
				rpc_name = rpc_name,
				target_peers = target_peers,
				arg_count = arg_cnt,
				args = args,
			}, rec_off, payload_end
		elseif rtype == REC.KEYFRAME then
			if skip_kf then
				s:seek(payload_end)
				return rtype, nil, rec_off, payload_end
			end
			local kf, kerr = self:decode_keyframe_payload(payload_end)
			if kerr then return nil, kerr end
			return rtype, kf, rec_off, payload_end
		elseif rtype == REC.HB_STATE then
			local ver = s:read_u8() or 0
			local flags = s:read_u8() or 0
			local tod = s:read_raw_str() or ""
			local weather = s:read_raw_str() or ""
			local pcnt = s:read_u8() or 0
			local perks = {}
			for i = 1, pcnt do
				if (s:tell() or payload_end) >= payload_end then break end
				local slot = s:read_u8() or 0
				local peer_id = s:read_raw_str() or ""
				local perk = s:read_raw_str() or ""
				local pflags = s:read_u8() or 0
				local val_a = s:read_u16le() or 0
				local val_b = s:read_u16le() or 0
				perks[i] = {
					slot = slot,
					peer_id = peer_id,
					perk = perk,
					pflags = pflags,
					val_a = val_a,
					val_b = val_b,
				}
			end
			local hcnt = ((s:tell() or payload_end) < payload_end) and (s:read_u8() or 0) or 0
			local hud = {}
			for i = 1, hcnt do
				if (s:tell() or payload_end) >= payload_end then break end
				local txt = s:read_raw_str() or ""
				local a = s:read_u8() or 255
				local r = s:read_u8() or 240
				local g = s:read_u8() or 220
				local b = s:read_u8() or 140
				hud[i] = { text = txt, a = a, r = r, g = g, b = b }
			end
			local vip_slot = 0
			local jugg_slot = 0
			local player_scales = nil
			local veh_scales = nil
			if (s:tell() or payload_end) < payload_end then
				vip_slot = s:read_u8() or 0
				if (s:tell() or payload_end) < payload_end then
					jugg_slot = s:read_u8() or 0
				end
				if (s:tell() or payload_end) < payload_end then
					local scnt = s:read_u8() or 0
					if scnt > 0 then
						player_scales = {}
						for _ = 1, scnt do
							if (s:tell() or payload_end) + 3 > payload_end then break end
							local sl = s:read_u8() or 0
							local sc100 = s:read_u16le() or 100
							if sl > 0 and sc100 >= 40 and sc100 <= 300 then
								player_scales[sl] = sc100 / 100.0
							end
						end
					end
				end
				if (s:tell() or payload_end) < payload_end then
					local vcnt = s:read_u8() or 0
					if vcnt > 0 then
						veh_scales = {}
						for _ = 1, vcnt do
							if (s:tell() or payload_end) + 4 > payload_end then break end
							local gid = s:read_u16le() or 0
							local sc100 = s:read_u16le() or 100
							if gid > 0 and sc100 >= 40 and sc100 <= 300 then
								veh_scales[gid] = sc100 / 100.0
							end
						end
					end
				end
			end
			s:seek(payload_end)
			return rtype, {
				version = ver,
				flags = flags,
				bal_on = (flags % 2) >= 1,
				blackout = (floor(flags / 2) % 2) >= 1,
				tod = tod,
				weather = weather,
				perks = perks,
				hud = hud,
				vip_slot = vip_slot > 0 and vip_slot or nil,
				jugg_slot = jugg_slot > 0 and jugg_slot or nil,
				player_scales = player_scales,
				veh_scales = veh_scales,
			}, rec_off, payload_end
		else
			-- PLAYER_META 或未知扩展记录：安全跳过
			s:seek(payload_end)
			return rtype, nil, rec_off, payload_end
		end
	end

	-- -------------------------------------------------------------------------
	-- 纯 Lua VirtualGameSession（完整实现全部 GameSession 接口，owned 恒为 false）
	-- -------------------------------------------------------------------------
	local VirtualGameSession = {}
	VirtualGameSession.__index = VirtualGameSession

	local function default_materialize(v)
		if raw_type(v) ~= "table" then
			return v
		end
		return clone_shadow(v)
	end

	function VirtualGameSession.new(opts)
		opts = opts or {}
		return setmetatable({
			_is_virtual_session = true,
			objects = {},
			host_peer = opts.host_peer or "__replay_host__",
			my_peer = opts.my_peer or "__local_spectator__",
			peer_list = opts.peer_list or { opts.host_peer or "__replay_host__" },
			in_session_flag = true,
			fields_arrays = opts.fields_arrays or {}, -- [go_type] = { [bidx] = fname }
			field_types = opts.field_types or {}, -- [go_type] = { [fname] = ftype }
			materialize = opts.materialize or default_materialize,
			default_for_type = opts.default_for_type,
			batch_scratch = {},
		}, VirtualGameSession)
	end

	-- 内部接口：供回放引擎写入
	function VirtualGameSession:replay_create(go_id, kind, go_type, owner_peer, fields)
		self.objects[go_id] = {
			go_id = go_id,
			kind = kind,
			go_type = go_type,
			owner_peer = owner_peer,
			fields = fields or {},
			dirty = true,
		}
	end

	function VirtualGameSession:replay_update(go_id, updates)
		local obj = self.objects[go_id]
		if not obj then return false end
		local f = obj.fields
		for i = 1, #updates do
			local pair = updates[i]
			f[pair[1]] = pair[2]
		end
		obj.dirty = true
		return true
	end

	function VirtualGameSession:replay_migrate(go_id, new_owner_peer)
		local obj = self.objects[go_id]
		if not obj then return false end
		obj.owner_peer = new_owner_peer
		return true
	end

	function VirtualGameSession:replay_destroy(go_id)
		self.objects[go_id] = nil
	end

	function VirtualGameSession:replay_replace_all(new_objects)
		self.objects = {}
		for gid, obj in pairs(new_objects) do
			self.objects[gid] = {
				go_id = obj.go_id,
				kind = obj.kind,
				go_type = obj.go_type,
				owner_peer = obj.owner_peer,
				fields = clone_fields(obj.fields),
				create_ms = obj.create_ms,
				from_kf = obj.from_kf,
				armed_ms = obj.armed_ms,
				collided_ms = obj.collided_ms,
				dirty = true,
			}
		end
	end

	function VirtualGameSession:mark_all_dirty()
		for _, obj in pairs(self.objects) do
			obj.dirty = true
		end
	end

	-- 对外 GameSession 兼容方法（冒号与点号调用均支持）
	function VirtualGameSession:in_session(peer_id)
		if not self.in_session_flag then
			return false
		end
		if peer_id == nil then
			return true
		end
		if peer_id == self.my_peer then
			return true
		end
		for i = 1, #self.peer_list do
			if self.peer_list[i] == peer_id then
				return true
			end
		end
		return false
	end

	function VirtualGameSession:game_session_host()
		return self.host_peer
	end

	function VirtualGameSession:other_peers()
		local out = {}
		for i = 1, #self.peer_list do
			local p = self.peer_list[i]
			if p ~= self.my_peer then
				out[#out + 1] = p
			end
		end
		return out
	end

	function VirtualGameSession:synchronized_peers()
		return self:other_peers()
	end

	function VirtualGameSession:peers()
		local out = self:other_peers()
		out[#out + 1] = self.my_peer
		return out
	end

	function VirtualGameSession:host_error()
		return false
	end

	function VirtualGameSession:broken_connection()
		return nil
	end

	function VirtualGameSession:wants_to_leave()
		return nil
	end

	function VirtualGameSession:leave()
		self.in_session_flag = false
	end

	function VirtualGameSession:shutdown_game_session_host()
		self.in_session_flag = false
	end

	function VirtualGameSession:make_game_session_host()
		return
	end

	function VirtualGameSession:game_object_exists(go_id)
		return go_id ~= nil and self.objects[go_id] ~= nil
	end

	function VirtualGameSession:game_object_type(go_id)
		local obj = go_id and self.objects[go_id]
		return obj and obj.go_type or nil
	end

	function VirtualGameSession:game_object_is_type(go_id, expected_type)
		local obj = go_id and self.objects[go_id]
		return obj ~= nil and obj.go_type == expected_type
	end

	-- 硬规矩：回放端所有对象恒为非本地拥有
	function VirtualGameSession:game_object_owned(_go_id)
		return false
	end

	function VirtualGameSession:game_object_owner(go_id)
		local obj = go_id and self.objects[go_id]
		return obj and obj.owner_peer or self.host_peer
	end

	function VirtualGameSession:objects_owned_by(peer_id)
		local out = {}
		for gid, obj in pairs(self.objects) do
			if obj.owner_peer == peer_id then
				out[#out + 1] = gid
			end
		end
		return out
	end

	function VirtualGameSession:game_object_field(go_id, field_name)
		local obj = go_id and self.objects[go_id]
		if not obj then
			return nil
		end
		local v = obj.fields[field_name]
		if v == nil and self.default_for_type then
			local ft_map = self.field_types[obj.go_type]
			local ftype = ft_map and ft_map[field_name]
			if ftype then
				return self.default_for_type(ftype)
			end
			return nil
		end
		return self.materialize(v)
	end

	function VirtualGameSession:game_object_field_batched(go_id, only_update_when_changed)
		local obj = go_id and self.objects[go_id]
		if not obj then
			return nil
		end
		if only_update_when_changed and not obj.dirty then
			return nil
		end
		local farr = self.fields_arrays[obj.go_type]
		if not farr then
			return nil
		end
		local out = self.batch_scratch
		local f = obj.fields
		local mat = self.materialize
		local ft_map = self.field_types[obj.go_type]
		local def_fn = self.default_for_type
		local n = #farr
		for i = 1, n do
			local fname = farr[i]
			if fname then
				local v = f[fname]
				if v == nil and def_fn and ft_map then
					local ftype = ft_map[fname]
					out[i] = ftype and def_fn(ftype) or nil
				else
					out[i] = mat(v)
				end
			else
				out[i] = nil
			end
		end
		for i = n + 1, #out do
			out[i] = nil
		end
		if only_update_when_changed then
			obj.dirty = false
		end
		return out
	end

	-- 回放端外部组件尝试回写/创删对象时全部静默拦截
	function VirtualGameSession:set_game_object_field(_go_id, _field_name, _val)
		return
	end

	function VirtualGameSession:create_game_object(_go_type, _init_data)
		return CFG.INVALID_GO_ID
	end

	function VirtualGameSession:destroy_game_object(_go_id)
		return
	end

	function VirtualGameSession:migrate_game_object(_go_id, _new_owner)
		return
	end

	-- -------------------------------------------------------------------------
	-- 纯 Lua 共享判定辅助（CoreUtil）与分块/分帧战斗强度扫描器（IntensityScanner）
	-- 收敛至表内，避免消耗外层 local 变量配额
	-- -------------------------------------------------------------------------
	local CoreUtil = {}

	function CoreUtil.is_enemy_go_type(go_type)
		if raw_type(go_type) ~= "string" then return false end
		local cleaned = sgsub(go_type, "enemy_target", "")
		return sfind(cleaned, "enemy", 1, true) ~= nil and sfind(cleaned, "character", 1, true) == nil
	end

	function CoreUtil.is_character_go_type(go_type)
		if raw_type(go_type) ~= "string" then return false end
		return sfind(go_type, "character", 1, true) ~= nil and not CoreUtil.is_enemy_go_type(go_type)
	end

	function CoreUtil.is_objective_go_type(go_type)
		if raw_type(go_type) ~= "string" then return false end
		return sfind(go_type, "objective", 1, true) ~= nil
	end

	-- 原版带 constitution 倒地/断带/濒死缓冲血量的敌怪（1-based unit_path 索引 -> 负 constitution 死亡线）
	-- 【源码】lua__generated__unit_paths.lua + lua__components__health_component.lua:173 + 各敌怪单位配置表
	CoreUtil.ENEMY_CONSTITUTION_BY_UP = {
		[3] = -750,   -- characters/bug_hls/bug_hls（影虫）
		[8] = -450,   -- characters/bug_stalker/bug_stalker（潜行虫）
		[11] = -50,   -- characters/bug_warrior/bug_warrior
		[12] = -1000, -- characters/bug_warrior/bug_warrior_commander
		[13] = -100,  -- characters/bug_warrior/bug_warrior_elite
		[18] = -500,  -- characters/cyborg_berserker/cyborg_berserker
		[29] = -400,  -- characters/cyborg_hulk/cyborg_hulk（巨型者）
		[30] = -1000, -- characters/cyborg_hulk_assassinate/cyborg_hulk_assassinate（首领）
		[31] = -1000, -- characters/cyborg_ifv/cyborg_ifv（坦克）
	}

	-- 【源码】lua__components__health_component.lua:173 state.constitution = -(health_info.constitution or 0)
	-- 潜兵有倒地缓冲 constitution=-100，坦克/首领/巨型者等敌怪按 unit_path 查原版 constitution（运行时会再用真实 health_state.constitution 复核）
	function CoreUtil.shadow_constitution(obj)
		local f = obj and obj.fields
		if f and raw_type(f.constitution) == "number" then
			return f.constitution
		end
		if CoreUtil.is_character_go_type(obj and obj.go_type) then
			return -100
		end
		local up = f and f.unit_path
		if raw_type(up) == "number" then
			local econ = CoreUtil.ENEMY_CONSTITUTION_BY_UP[up]
			if econ ~= nil then
				return econ
			end
		end
		return 0
	end

	-- 单人模式剩余命数（extra_lives）时间线构建与二分查询（供 IntensityScanner、Hud.update 与离线单测共用）
	-- 【源码】lua__states__state_game.lua:2435-2485, 3348-3351（报复打击初始 2 条命，普通图初始 1 条命，完成目标 +1 上限 2，独存自动复活 -1）
	function CoreUtil.build_solo_lives_timeline(init_lives, events)
		local cur = raw_type(init_lives) == "number" and floor(init_lives) or 1
		if cur < 0 then cur = 0 end
		local tl = { { t_ms = 0, lives = cur } }
		if raw_type(events) ~= "table" or #events == 0 then
			return tl
		end
		local sorted = {}
		for i = 1, #events do
			sorted[i] = events[i]
		end
		tsort(sorted, function(a, b)
			if a.t_ms ~= b.t_ms then return a.t_ms < b.t_ms end
			return (a.order or 0) < (b.order or 0)
		end)
		for i = 1, #sorted do
			local ev = sorted[i]
			local nxt = cur
			if ev.kind == "respawn" then
				nxt = cur > 0 and (cur - 1) or 0
			elseif ev.kind == "obj_done" then
				nxt = cur < 2 and (cur + 1) or cur
			elseif ev.kind == "genocide_reset" then
				nxt = raw_type(ev.val) == "number" and floor(ev.val) or 2
			end
			if nxt ~= cur then
				cur = nxt
				local last = tl[#tl]
				if last and last.t_ms == ev.t_ms then
					last.lives = cur
				else
					tl[#tl + 1] = { t_ms = ev.t_ms, lives = cur }
				end
			end
		end
		return tl
	end

	function CoreUtil.query_solo_lives(timeline, t_ms, fallback)
		if raw_type(timeline) ~= "table" or #timeline == 0 then
			return fallback
		end
		local q = raw_type(t_ms) == "number" and t_ms or 0
		local lo, hi = 1, #timeline
		local ans = timeline[1].lives
		while lo <= hi do
			local mid = floor((lo + hi) * 0.5)
			if timeline[mid].t_ms <= q then
				ans = timeline[mid].lives
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
		return ans
	end

	function CoreUtil.is_target_dead_in_shadow(obj)
		local f = obj and obj.fields
		if not f then return false end
		local hp = f.hitpoints
		if raw_type(hp) ~= "number" then
			return false
		end
		return hp <= CoreUtil.shadow_constitution(obj)
	end

	function CoreUtil.is_target_alive_in_shadow(obj)
		return not CoreUtil.is_target_dead_in_shadow(obj)
	end

	function CoreUtil.is_target_level_intact(obj)
		if not obj or not obj.fields then return true end
		if CoreUtil.is_target_dead_in_shadow(obj) then return false end
		local f = obj.fields
		if raw_type(f.mission_state) == "number" and f.mission_state ~= 0 then return false end
		if raw_type(f.current_stage_index) == "number" and f.current_stage_index > 1 then return false end
		if f.activated == true then return false end
		if raw_type(f.shuttle_state) == "number" and f.shuttle_state > 0 then return false end
		return true
	end

	-- -------------------------------------------------------------------------
	-- 5～8 人房间回放适配辅助（纯 Lua，供运行时与离线校验脚本共用）
	-- -------------------------------------------------------------------------
	function CoreUtil.utf8_truncate(s, max_chars)
		if raw_type(s) ~= "string" then return "" end
		local limit = (raw_type(max_chars) == "number" and max_chars > 0) and floor(max_chars) or 10 -- 【暂定】默认最多显示 10 个字符
		local len = #s
		if len == 0 then return "" end
		local i = 1
		local chars = 0
		while i <= len and chars < limit do
			local b = sbyte(s, i)
			local step = 1
			if b >= 240 then
				step = 4
			elseif b >= 224 then
				step = 3
			elseif b >= 192 then
				step = 2
			end
			if i + step - 1 > len then
				break
			end
			i = i + step
			chars = chars + 1
		end
		return ssub(s, 1, i - 1)
	end

	-- 计算录像至少需要的玩家槽位（看回放者占 0 个玩家位置，见 design.md；取清洗后花名册与文件头的最大槽位号）
	function CoreUtil.required_player_slots(nrec)
		if raw_type(nrec) ~= "table" then
			return 1, 0, 1
		end
		local seen = {}
		local max_slot = 0
		local function scan_list(list)
			if raw_type(list) ~= "table" then return end
			for i = 1, #list do
				local p = list[i]
				local slot = raw_type(p) == "table" and tonumber(p.slot_index) or nil
				if slot and slot >= 1 and slot <= CFG.MP8_MAX_PLAYERS then
					slot = floor(slot)
					seen[slot] = true
					if slot > max_slot then
						max_slot = slot
					end
				end
			end
		end
		scan_list(nrec.roster)
		if raw_type(nrec.header) == "table" and raw_type(nrec.header.initial_players) == "table" then
			scan_list(sanitize_roster(nrec.header.initial_players))
		end
		local unique_cnt = 0
		for _ in pairs(seen) do
			unique_cnt = unique_cnt + 1
		end
		local need = mmax(1, max_slot)
		return need, unique_cnt, max_slot
	end

	function CoreUtil.check_slot_capacity(nrec, local_max_slots)
		local cap = (raw_type(local_max_slots) == "number" and local_max_slots >= 1)
			and floor(local_max_slots) or CFG.VANILLA_MAX_PLAYERS
		local need, cnt = CoreUtil.required_player_slots(nrec)
		if need > cap then
			local msg = sformat(
				"录像需要 %d 个玩家位置（共 %d 人），但当前游戏只支持 %d 人模式；请关闭游戏，在 HellBox「多人」页打开「8 人房间」并装好核心后再开游戏播放",
				need, cnt, cap
			)
			return false, need, cap, msg
		end
		return true, need, cap, nil
	end

	-- 加载界面 active_players 按 slot_index 去重并升序排列（避免中途换人同槽画重复名牌）
	function CoreUtil.dedup_mission_start_players(src)
		if raw_type(src) ~= "table" then return {} end
		local by_slot = {}
		local extra = {}
		for i = 1, #src do
			local p = src[i]
			if raw_type(p) == "table" then
				local slot = tonumber(p.slot_index)
				if slot and slot >= 1 and slot <= CFG.MP8_MAX_PLAYERS then
					slot = floor(slot)
					if not by_slot[slot] then
						by_slot[slot] = p
					end
				else
					extra[#extra + 1] = p
				end
			end
		end
		local out = {}
		for slot = 1, CFG.MP8_MAX_PLAYERS do
			if by_slot[slot] then
				out[#out + 1] = by_slot[slot]
			end
		end
		for i = 1, #extra do
			out[#out + 1] = extra[i]
		end
		return out
	end

	-- 加载界面名牌坐标（设计尺寸 1280×720 居中坐标）：1～4 号照原版，5～8 号第二排，9～13 号继续往上叠排不越界
	-- 【源码】lua__states__state_mission_start.lua:1343-1345 (96 + 280 * (idx - 1) - 640, 54)
	function CoreUtil.mission_start_card_pos(idx)
		local i = (raw_type(idx) == "number" and idx >= 1) and floor(idx) or 1
		if i <= CFG.VANILLA_MAX_PLAYERS then
			return 96 + 280 * (i - 1) - 640, CFG.HUD_MARGIN_Y
		end
		local row = floor((i - 1) / CFG.VANILLA_MAX_PLAYERS)
		local col = ((i - 1) % CFG.VANILLA_MAX_PLAYERS) + 1
		local row_y = CFG.HUD_MARGIN_Y + row * (CFG.HUD_MINIMIZED_H + 12)
		return 96 + 280 * (col - 1) - 640, row_y
	end

	-- 收集当前可切换镜头的玩家槽位（按升序去重，合并局内活跃槽位与录像花名册）
	function CoreUtil.collect_cam_slots(roster, live_players)
		local seen = {}
		if raw_type(live_players) == "table" then
			for slot = 1, CFG.MP8_MAX_PLAYERS do
				local pinfo = live_players[slot]
				if raw_type(pinfo) == "table" and pinfo.player_go and pinfo.player_go.exists then
					local ok_e, ex = pcall(pinfo.player_go.exists, pinfo.player_go)
					if ok_e and ex then
						seen[slot] = true
					end
				end
			end
		end
		if raw_type(roster) == "table" then
			for i = 1, #roster do
				local rp = roster[i]
				local slot = raw_type(rp) == "table" and tonumber(rp.slot_index) or nil
				if slot and slot >= 1 and slot <= CFG.MP8_MAX_PLAYERS then
					seen[floor(slot)] = true
				end
			end
		end
		local slots = {}
		for slot = 1, CFG.MP8_MAX_PLAYERS do
			if seen[slot] then
				slots[#slots + 1] = slot
			end
		end
		if #slots == 0 then
			slots[1] = 1
		end
		return slots
	end

	function CoreUtil.next_cam_slot(cur_mode, slots)
		local cur = raw_type(cur_mode) == "number" and floor(cur_mode) or 0
		if raw_type(slots) ~= "table" or #slots == 0 then
			return 0
		end
		if cur <= 0 then
			return slots[1]
		end
		for i = 1, #slots do
			if slots[i] > cur then
				return slots[i]
			end
		end
		return 0
	end

	-- 2026-11-28 用户要：回放跟分屏阵亡后一样，W/A 换上一位、S/D 换下一位（只在玩家之间轮，首尾相接，不经过 ALL）
	function CoreUtil.step_cam_slot(cur_mode, slots, dir)
		if raw_type(slots) ~= "table" or #slots == 0 then
			return 0
		end
		local cur = raw_type(cur_mode) == "number" and floor(cur_mode) or 0
		local index
		for i = 1, #slots do
			if slots[i] == cur then index = i break end
		end
		if not index then
			return dir < 0 and slots[#slots] or slots[1]
		end
		return slots[(index - 1 + (dir < 0 and -1 or 1)) % #slots + 1]
	end

	-- 回放开场默认跟谁：录这局的人自己（花名册 owned），没有就第一位
	function CoreUtil.default_cam_slot(roster)
		if raw_type(roster) ~= "table" then return 0 end
		local first
		for i = 1, #roster do
			local rp = roster[i]
			local slot = raw_type(rp) == "table" and tonumber(rp.slot_index) or nil
			if slot and slot >= 1 and slot <= CFG.MP8_MAX_PLAYERS then
				if rp.owned then return floor(slot) end
				first = first or floor(slot)
			end
		end
		return first or 0
	end

	-- 生成镜头显示文字：优先读局内当前 player_go 实时名字（换槽准确），再回退花名册，UTF-8 安全截断
	function CoreUtil.format_cam_label(cam_mode, live_players, roster)
		if raw_type(cam_mode) ~= "number" or cam_mode <= 0 then
			return "ALL"
		end
		local slot = floor(cam_mode)
		local label = "P" .. tostring(slot)
		local found_name = nil
		if raw_type(live_players) == "table" then
			local pinfo = live_players[slot]
			if raw_type(pinfo) == "table" and pinfo.player_go and pinfo.player_go.exists and pinfo.player_go.get then
				local ok_e, ex = pcall(pinfo.player_go.exists, pinfo.player_go)
				if ok_e and ex then
					local ok_n, nm = pcall(pinfo.player_go.get, pinfo.player_go, "name")
					if ok_n and raw_type(nm) == "string" and nm ~= "" then
						found_name = nm
					end
				end
			end
		end
		if not found_name and raw_type(roster) == "table" then
			for i = 1, #roster do
				local rp = roster[i]
				if raw_type(rp) == "table" and rp.slot_index == slot and raw_type(rp.name) == "string" and rp.name ~= "" then
					found_name = rp.name
					break
				end
			end
		end
		if found_name and found_name ~= "" then
			label = label .. ":" .. CoreUtil.utf8_truncate(found_name, 10)
		end
		return label
	end

	-- 判断 camera_target 属性是否属于 CameraCTRL 分屏协议（peer_modes.lua:18-19 写入的 look_ahead=8..15 + is_reverse=true 暗号）
	function CoreUtil.is_peer_mode_wire(props)
		if raw_type(props) ~= "table" then return false end
		local la = props.look_ahead
		return props.is_reverse == true and raw_type(la) == "number" and la >= 7.5 and la <= 15.5
	end

	local function pair_max_span_xy(list)
		local n = #list
		if n <= 1 then return 0 end
		local max_d2 = 0
		for i = 1, n - 1 do
			local a = list[i]
			for j = i + 1, n do
				local b = list[j]
				local dx = (a.x or 0) - (b.x or 0)
				local dy = (a.y or 0) - (b.y or 0)
				local d2 = dx * dx + dy * dy
				if d2 > max_d2 then max_d2 = d2 end
			end
		end
		return math.sqrt(max_d2)
	end

	-- 公共视角（cam_mode == 0）目标与镜头高度规划（纯函数，供运行期 CameraManager 钩子与离线单测共用）：
	--   vanilla_targets: { { unit=..., x=..., y=..., props=... }, ... } 原版 camera_target.active==true 的活跃单位
	--   live_units:      { { unit=..., slot=..., x=..., y=..., props=... }, ... } 当前存活玩家（坐车取载具）按槽位升序
	--   anchor_slot:     全员分屏时的默认锚点槽位（优先录像拥有者 / 1 号位）
	-- 返回: { mode = "vanilla"|"split_group"|"split_anchor"|"empty", targets = {...}, want_dist = number|nil, span = number }
	function CoreUtil.compute_shared_cam_plan(vanilla_targets, live_units, anchor_slot)
		local vt = raw_type(vanilla_targets) == "table" and vanilla_targets or {}
		local lu = raw_type(live_units) == "table" and live_units or {}

		-- 1) 原版同屏 / 部分分屏：原版 saved_targets（未开分屏的玩家、载具、空投仓、撤离机）天然构成真实公共屏
		if #vt > 0 then
			local span = pair_max_span_xy(vt)
			if #vt == 1 or span <= CFG.SHARED_VANILLA_MAX_SPAN then
				return { mode = "vanilla", targets = vt, want_dist = nil, span = span }
			end
			-- 极端保护：saved_targets 中出现超远异常点时，以锚点（或首个目标）筛选近距组，避免镜头拉去荒野
			local pivot = vt[1]
			if anchor_slot and anchor_slot >= 1 then
				for i = 1, #lu do
					if lu[i].slot == anchor_slot then
						for j = 1, #vt do
							if vt[j].unit == lu[i].unit then pivot = vt[j] break end
						end
						break
					end
				end
			end
			local filtered = { pivot }
			local r2 = CFG.SHARED_SPLIT_NEAR_SPAN * CFG.SHARED_SPLIT_NEAR_SPAN
			for i = 1, #vt do
				local item = vt[i]
				if item ~= pivot then
					local dx = (item.x or 0) - (pivot.x or 0)
					local dy = (item.y or 0) - (pivot.y or 0)
					if (dx * dx + dy * dy) <= r2 then
						filtered[#filtered + 1] = item
					end
				end
			end
			local fspan = pair_max_span_xy(filtered)
			return { mode = "vanilla", targets = filtered, want_dist = nil, span = fspan }
		end

		-- 2) 全员分屏（saved_targets 为空）：优先锚定录像拥有者（或 1 号位，若阵亡则首位存活者）
		if #lu == 0 then
			return { mode = "empty", targets = {}, want_dist = nil, span = 0 }
		end

		local anchor = nil
		if raw_type(anchor_slot) == "number" and anchor_slot >= 1 then
			for i = 1, #lu do
				if lu[i].slot == anchor_slot then anchor = lu[i] break end
			end
		end
		if not anchor then
			for i = 1, #lu do
				if lu[i].slot == 1 then anchor = lu[i] break end
			end
		end
		if not anchor then
			anchor = lu[1]
		end

		-- 若有队友就在锚点附近（<= SHARED_SPLIT_NEAR_SPAN），自动并入同屏；全员分散时自然退回只跟锚点（1号/录像拥有者）
		local selected = { anchor }
		local seen_u = { [anchor.unit] = true }
		local r2 = CFG.SHARED_SPLIT_NEAR_SPAN * CFG.SHARED_SPLIT_NEAR_SPAN
		for i = 1, #lu do
			local item = lu[i]
			if item ~= anchor and not seen_u[item.unit] then
				local dx = (item.x or 0) - (anchor.x or 0)
				local dy = (item.y or 0) - (anchor.y or 0)
				if (dx * dx + dy * dy) <= r2 then
					seen_u[item.unit] = true
					selected[#selected + 1] = item
				end
			end
		end

		if #selected == 1 then
			return { mode = "split_anchor", targets = selected, want_dist = nil, span = 0 }
		end

		local span = pair_max_span_xy(selected)
		local want_dist = nil
		if span > CFG.SHARED_ZOOM_MIN_SPAN then
			local denom = mmax(1, CFG.SHARED_ZOOM_MAX_SPAN - CFG.SHARED_ZOOM_MIN_SPAN)
			local t = (span - CFG.SHARED_ZOOM_MIN_SPAN) / denom
			if t < 0 then t = 0 elseif t > 1 then t = 1 end
			want_dist = CFG.SHARED_ZOOM_BASE_DIST + (CFG.SHARED_ZOOM_MAX_DIST - CFG.SHARED_ZOOM_BASE_DIST) * t
		end
		return { mode = "split_group", targets = selected, want_dist = want_dist, span = span }
	end

	-- 直接从原版 Hud 实例的 hud_info + players 计算每个在场玩家状态栏的精确屏幕像素矩形
	-- 不依赖 Hud.draw_hud_background 钩子与跨帧缓存，天然兼容原版 4 人与 hellbox_8p 4×4 排布及任意 ui_scale
	-- 【源码】lua__hud__hud.lua:1407-1418, 1972-1987 / lua__gui__hd_gui.lua:40-44, 658-677
	function CoreUtil.compute_hud_panel_rects(hud_inst, gui, fallback_players)
		local rects = {}
		if raw_type(hud_inst) ~= "table" or raw_type(gui) ~= "table" then
			return rects
		end
		local hud_info = hud_inst.hud_info
		local players = raw_type(hud_inst.players) == "table" and hud_inst.players or fallback_players
		if raw_type(hud_info) ~= "table" or raw_type(players) ~= "table" then
			return rects
		end

		local sc = (raw_type(gui.ui_scale) == "number" and gui.ui_scale > 0) and gui.ui_scale or 1
		local ox = raw_type(gui.resolution_offset_x) == "number" and gui.resolution_offset_x or 0
		local oy = raw_type(gui.resolution_offset_y) == "number" and gui.resolution_offset_y or 0

		local function read_xy(v)
			if not v then return nil, nil end
			if raw_type(v) == "table" then
				if raw_type(v.x) == "number" and raw_type(v.y) == "number" then
					return v.x, v.y
				end
				return nil, nil
			end
			local v3 = rawget(_G, "Vector3")
			if v3 and raw_type(v3.to_elements) == "function" then
				local ok, vx, vy = pcall(v3.to_elements, v)
				if ok and raw_type(vx) == "number" and raw_type(vy) == "number" then
					return vx, vy
				end
			end
			local ok_x, vx = pcall(function() return v.x end)
			local ok_y, vy = pcall(function() return v.y end)
			if ok_x and ok_y and raw_type(vx) == "number" and raw_type(vy) == "number" then
				return vx, vy
			end
			return nil, nil
		end

		local n = #players
		for i = 1, n do
			local p = players[i]
			local info = hud_info[i]
			if raw_type(p) == "table" and raw_type(info) == "table" and not info._hb8_hidden then
				local exists = false
				if p.player_go and raw_type(p.player_go.exists) == "function" then
					local ok_e, ex = pcall(p.player_go.exists, p.player_go)
					exists = (ok_e and ex == true)
				end
				if exists then
					local dx, dy = read_xy(info.player_hud_pos)
					if not dx and raw_type(hud_inst.get_player_hud_pos) == "function" then
						local ok_p, gp = pcall(hud_inst.get_player_hud_pos, hud_inst, i)
						if ok_p and gp then
							dx, dy = read_xy(gp)
						end
					end
					if dx and dy then
						local dw = (raw_type(info.width) == "number" and info.width > 0) and info.width or 248
						local dh = (raw_type(info.current_height) == "number" and info.current_height > 0) and info.current_height
							or ((raw_type(info.target_height) == "number" and info.target_height > 0) and info.target_height or CFG.HUD_PANEL_NORMAL_H)
						local real_slot = i
						if p.player_go and raw_type(p.player_go.get) == "function" then
							local ok_i, idx = pcall(p.player_go.get, p.player_go, "index")
							if ok_i and raw_type(idx) == "number" and idx >= 1 and idx <= CFG.MP8_MAX_PLAYERS then
								real_slot = floor(idx)
							end
						end
						-- 原版 basicbox_01 面板高度即 height（已含 color_bar=6 与 name_bar=29），外框上下各 1px
						rects[real_slot] = {
							slot = real_slot,
							list_idx = i,
							x = dx * sc + ox,
							y = dy * sc + oy,
							w = dw * sc,
							h = dh * sc,
						}
					end
				end
			end
		end
		return rects
	end

	-- 客机录像 RPC 静态过滤规则（ReplayPlayer 与 IntensityScanner 共用，保证收集与实际分发一致）
	-- 返回: allow(bool), drop_reason(nil | "to_drop" | "master_only")
	function CoreUtil.should_accept_client_rpc(rname, dir, tmode)
		if dir == 0 and tmode == TMODE.TO then
			if not CLIENT_DIR0_TO_ALLOW[rname] then
				return false, "to_drop"
			end
			return true, nil
		end
		if CLIENT_MASTER_ONLY_RPCS[rname] then
			return false, "master_only"
		end
		return true, nil
	end

	-- 按回放时间挑选 <= target_ms 的聊天记录，返回"新的在前"列表（最多 max_count 条，默认 100）
	function CoreUtil.chat_upto(msgs, target_ms, max_count)
		local out = {}
		if raw_type(msgs) ~= "table" or #msgs == 0 then
			return out
		end
		local limit = (raw_type(max_count) == "number" and max_count > 0) and floor(max_count) or CFG.CHAT_HISTORY_MAX
		local t_lim = raw_type(target_ms) == "number" and target_ms or 0
		local matched = {}
		for i = 1, #msgs do
			local m = msgs[i]
			if raw_type(m) == "table" and raw_type(m.t_ms) == "number" and m.t_ms <= t_lim then
				matched[#matched + 1] = m
			end
		end
		local n = #matched
		local start_i = mmax(1, n - limit + 1)
		for i = n, start_i, -1 do
			out[#out + 1] = matched[i]
		end
		return out
	end

	-- 强度扫描关注的开火/攻击 RPC 表（对照 lua__generated__network_messages.lua）
	CoreUtil.FIRE_RPCS = {
		rpc_firearm_fire_single = true,
		rpc_melee = true,
		rpc_melee_special = true,
		rpc_arcweapon_hits = true,
		rpc_arcweapon_shotgun_blast = true,
		rpc_turret_fire_single = true,
		rpc_launcher_turret_fire_single = true,
		rpc_tesla_tower_shoot = true,
		rpc_enemy_shoot_event = true,
		rpc_enemy_shoot_single = true,
		rpc_pattern_shoot_event = true,
		rpc_artillery = true,
		rpc_spawn_strike = true,
		rpc_spawn_strike_position = true,
	}

	-- 强度扫描关注的实体字段白名单（其余字段零分配 skip_value）
	CoreUtil.SCAN_WATCH_FIELDS = {
		hitpoints = true,
		constitution = true,
		unit_path = true,
		enemies_killed = true,
		firing_auto = true,
		rounds_normalized = true,
		mission_state = true,
		current_stage_index = true,
		activated = true,
		shuttle_state = true,
		identifier = true,
		avatar_unit = true,
		name = true,
		index = true,
	}

	-- 强度扫描关注解析参数的 RPC 白名单（其余非 FIRE RPC 直接跳过 payload）
	CoreUtil.SCAN_WATCH_RPCS = {
		rpc_activate_stratagem = true,
		rpc_on_mission_state_changed = true,
		rpc_animation_event = true,
		rpc_text_chat = true,
		rpc_on_respawn = true,
	}

	local IntensityScanner = {}
	IntensityScanner.__index = IntensityScanner

	local function create_scanner_from_parts(stream, body_start, body_end, dict_src, duration_ms, roster, level_obj_meta, is_server_rec)
		local dict = {}
		if raw_type(dict_src) == "table" then
			for k, v in pairs(dict_src) do
				dict[k] = v
			end
		end
		local peer_to_name = {}
		local slot_to_name = {}
		if raw_type(roster) == "table" then
			for i = 1, #roster do
				local rp = roster[i]
				local nm = rp.name
				if raw_type(nm) == "string" and nm ~= "" then
					if rp.peer_id and rp.peer_id ~= "" then peer_to_name[rp.peer_id] = nm end
					if rp.owner_peer and rp.owner_peer ~= "" then peer_to_name[rp.owner_peer] = nm end
					if raw_type(rp.slot_index) == "number" and rp.slot_index >= 1 and rp.slot_index <= CFG.MP8_MAX_PLAYERS then
						slot_to_name[floor(rp.slot_index)] = nm
					end
				end
			end
		end
		local num_secs = mmax(1, ceil(mmax(0, duration_ms or 0) / 1000))
		local bins = {}
		for i = 1, num_secs do
			bins[i] = { sec = i - 1, kills = 0, stratagems = 0, fires = 0, intensity = 0 }
		end
		stream:seek(body_start)
		return setmetatable({
			stream = stream,
			body_start = body_start,
			body_end = body_end,
			dict = dict,
			is_server_rec = (is_server_rec ~= false),
			duration_ms = duration_ms or 0,
			num_secs = num_secs,
			bins = bins,
			markers = {},
			chat_msgs = {}, -- 按时间顺序收集的聊天：{ t_ms, slot, text, sender, name }
			level_first_change_ms = {}, -- [lid] = 首次单向变化时刻（ms）
			level_meta = {}, -- [lid] = { go_id, go_type }
			level_obj_meta = level_obj_meta, -- 可选：运行时从引擎 Unit.level + LuaSettingsManager 采集的 [lid] = { level_gid, ignore, name_single, name_plural }
			obj_units = {}, -- [go_id] = { go_id, kind, go_type, level_id, completed_ms, pre_completed }
			objs = {}, -- [go_id] = 轻量状态表
			avatar_to_name = {}, -- [avatar_go_id] = player_name
			peer_to_name = peer_to_name,
			slot_to_name = slot_to_name,
			obj_complete_seen = {}, -- [go_id] = true（防同目标重复打标）
			extract_seen_go = {}, -- [go_id] = true
			pm_count = 0, -- 当前活跃 player_mission 数（用于识别单人模式）
			is_genocide = false, -- 是否报复打击地图（单人初始 2 条命）
			lives_events = {}, -- 单人 extra_lives 变更事件列表
			solo_lives_timeline = nil, -- _finalize 生成的 { { t_ms, lives }, ... }
			cur_t_ms = 0,
			done = false,
			records_scanned = 0,
			max_intensity = 0,
			peak_sec = 0,
			total_kills = 0,
			total_stratagems = 0,
			total_fires = 0,
			elapsed_ms = 0,
		}, IntensityScanner)
	end

	function IntensityScanner.from_nrec(nrec, level_obj_meta)
		if not nrec then return nil, "nil nrec" end
		local stream, err
		if nrec._raw_data then
			stream = NrecStream.from_string(nrec._raw_data)
		elseif nrec.path and nrec.path ~= "" then
			stream, err = NrecStream.from_file(nrec.path)
			if not stream then return nil, err end
		else
			return nil, "无法为强度扫描打开独立数据流"
		end
		local is_server_rec = not (nrec.header and nrec.header.is_server == false)
		return create_scanner_from_parts(stream, nrec.body_start, nrec.body_end, nrec.dict, nrec.duration_ms, nrec.roster, level_obj_meta, is_server_rec)
	end

	function IntensityScanner.open_file(path, level_obj_meta)
		local nf, err = NrecFile.open(path)
		if not nf then return nil, err end
		local sc, serr = IntensityScanner.from_nrec(nf, level_obj_meta)
		nf:close()
		return sc, serr
	end

	function IntensityScanner:close()
		if self.stream then
			self.stream:close()
			self.stream = nil
		end
	end

	function IntensityScanner:_ensure_bin(t_ms)
		local idx = floor(mmax(0, t_ms) / 1000) + 1
		if idx > self.num_secs then
			for i = self.num_secs + 1, idx do
				self.bins[i] = { sec = i - 1, kills = 0, stratagems = 0, fires = 0, intensity = 0 }
			end
			self.num_secs = idx
		end
		return self.bins[idx]
	end

	function IntensityScanner:_note_level_change(lid, t_ms)
		if raw_type(lid) ~= "number" then return end
		local prev = self.level_first_change_ms[lid]
		if prev == nil or t_ms < prev then
			self.level_first_change_ms[lid] = t_ms
		end
	end

	function IntensityScanner:_push_marker(kind, t_ms, go_id, detail, extra)
		local m = {
			kind = kind,
			t_ms = t_ms,
			go_id = go_id,
			detail = detail,
		}
		if extra then
			m.level_id = extra.level_id
			m.go_type = extra.go_type
			m.group_total = extra.group_total
		end
		self.markers[#self.markers + 1] = m
	end

	-- 按原版规则汇总多物件目标（如 3 门防空炮、3 个虫巢、多个信标）并在整组全部完成时仅发出 1 个完成标记，
	-- 同时过滤 ignore_objective_logic=true 的附属物件（如防空干扰关闭终端）。
	-- 【源码】lua__components__objective_destroy_object_component.lua:22-120 / objective_interact_object_component.lua:197,297
	function IntensityScanner:_emit_grouped_objective_markers()
		local all_units = {}
		for _, u in pairs(self.obj_units) do
			all_units[#all_units + 1] = u
		end
		if #all_units == 0 then return end
		tsort(all_units, function(a, b) return (a.go_id or 0) < (b.go_id or 0) end)

		local groups = {} -- [gkey] = { units = {} }
		local group_keys = {}
		local function add_to_group(gkey, u)
			local g = groups[gkey]
			if not g then
				g = { units = {} }
				groups[gkey] = g
				group_keys[#group_keys + 1] = gkey
			end
			g.units[#g.units + 1] = u
		end

		local lmeta = self.level_obj_meta
		if raw_type(lmeta) == "table" then
			-- 运行时精确模式：直接使用引擎 Unit.level 分组与 LuaSettingsManager.objective_info.ignore_objective_logic
			for i = 1, #all_units do
				local u = all_units[i]
				local meta = u.level_id ~= nil and lmeta[u.level_id] or nil
				if not (meta and meta.ignore == true) then
					local gkey
					if meta and meta.level_gid ~= nil then
						gkey = tostring(u.go_type or "obj") .. "#lvl:" .. tostring(meta.level_gid)
					else
						gkey = "go:" .. tostring(u.go_id)
					end
					add_to_group(gkey, u)
				end
			end
		else
			-- 纯离线无引擎兜底：同类型摧毁目标按相邻 identifier(<=4) 聚类成组，
			-- 并跳过严格夹在多物件摧毁组 identifier 区间内的附属互动终端（如防空干扰终端）
			local destroy_by_type = {}
			local other_units = {}
			for i = 1, #all_units do
				local u = all_units[i]
				local gt = u.go_type
				if u.kind == 2 and raw_type(u.level_id) == "number" and raw_type(gt) == "string"
					and sfind(gt, "objective_destroy_object", 1, true) ~= nil then
					local list = destroy_by_type[gt]
					if not list then list = {}; destroy_by_type[gt] = list end
					list[#list + 1] = u
				else
					other_units[#other_units + 1] = u
				end
			end

			local multi_destroy_ranges = {}
			local dtypes = {}
			for gt in pairs(destroy_by_type) do dtypes[#dtypes + 1] = gt end
			tsort(dtypes)
			for di = 1, #dtypes do
				local gt = dtypes[di]
				local list = destroy_by_type[gt]
				tsort(list, function(a, b) return a.level_id < b.level_id end)
				local cluster_id = 0
				local cur_min, cur_max, cur_cnt = nil, nil, 0
				local prev_lid = nil
				for i = 1, #list do
					local u = list[i]
					if prev_lid == nil or (u.level_id - prev_lid) > CFG.OBJ_OFFLINE_CLUSTER_LID_GAP then
						if cur_cnt > 1 then
							multi_destroy_ranges[#multi_destroy_ranges + 1] = { min_lid = cur_min, max_lid = cur_max }
						end
						cluster_id = cluster_id + 1
						cur_min, cur_max, cur_cnt = u.level_id, u.level_id, 1
					else
						cur_max = u.level_id
						cur_cnt = cur_cnt + 1
					end
					prev_lid = u.level_id
					add_to_group(gt .. "#off:" .. tostring(cluster_id), u)
				end
				if cur_cnt > 1 then
					multi_destroy_ranges[#multi_destroy_ranges + 1] = { min_lid = cur_min, max_lid = cur_max }
				end
			end

			for i = 1, #other_units do
				local u = other_units[i]
				local skip_aux = false
				if u.kind == 2 and raw_type(u.level_id) == "number" and u.go_type == "level_entity_objective_interact_object" then
					for r = 1, #multi_destroy_ranges do
						local rg = multi_destroy_ranges[r]
						if u.level_id > rg.min_lid and u.level_id < rg.max_lid then
							skip_aux = true
							break
						end
					end
				end
				if not skip_aux then
					add_to_group("go:" .. tostring(u.go_id), u)
				end
			end
		end

		for i = 1, #group_keys do
			local g = groups[group_keys[i]]
			local units = g.units
			local total = #units
			local done_cnt = 0
			local live_done_cnt = 0
			local last_ms = -1
			local last_u = nil
			for j = 1, total do
				local u = units[j]
				if u.completed_ms ~= nil then
					done_cnt = done_cnt + 1
					live_done_cnt = live_done_cnt + 1
					if u.completed_ms > last_ms or (u.completed_ms == last_ms and last_u and (u.go_id or 0) < (last_u.go_id or 0)) then
						last_ms = u.completed_ms
						last_u = u
					end
				elseif u.pre_completed then
					done_cnt = done_cnt + 1
				end
			end
			if total > 0 and done_cnt == total and live_done_cnt > 0 and last_u then
				self:_push_marker("objective", last_ms, last_u.go_id, nil, {
					level_id = last_u.level_id,
					go_type = last_u.go_type,
					group_total = total,
				})
				if not self.is_genocide and last_u.completed_solo then
					self.lives_events[#self.lives_events + 1] = {
						t_ms = last_ms,
						order = 2,
						kind = "obj_done",
					}
				end
			end
		end
	end

	function IntensityScanner:_finalize()
		self:_emit_grouped_objective_markers()
		self.solo_lives_timeline = CoreUtil.build_solo_lives_timeline(self.is_genocide and 2 or 1, self.lives_events)
		local w_k = CFG.INTENSITY_W_KILL
		local w_s = CFG.INTENSITY_W_STRATAGEM
		local w_f = CFG.INTENSITY_W_FIRE
		local max_v = 0
		local peak_s = 0
		local tk, ts, tf = 0, 0, 0
		for i = 1, self.num_secs do
			local b = self.bins[i]
			local v = b.kills * w_k + b.stratagems * w_s + b.fires * w_f
			b.intensity = v
			tk = tk + b.kills
			ts = ts + b.stratagems
			tf = tf + b.fires
			if v > max_v then
				max_v = v
				peak_s = b.sec
			end
		end
		self.max_intensity = max_v
		self.peak_sec = peak_s
		self.total_kills = tk
		self.total_stratagems = ts
		self.total_fires = tf
		if #self.markers > 1 then
			tsort(self.markers, function(a, b)
				if a.t_ms ~= b.t_ms then return a.t_ms < b.t_ms end
				return (a.go_id or 0) < (b.go_id or 0)
			end)
		end
		self.objs = {}
		self.obj_units = {}
		self.done = true
		self:close()
	end

	function IntensityScanner:_handle_go_field(o, fname, fval, is_create)
		local t_ms = self.cur_t_ms
		if fname == "identifier" and raw_type(fval) == "number" then
			o.identifier = fval
			if o.kind == 2 then
				self.level_meta[fval] = { go_id = o.go_id, go_type = o.go_type }
			end
			local ou = self.obj_units[o.go_id]
			if ou then
				ou.level_id = fval
			end
		elseif fname == "constitution" and raw_type(fval) == "number" then
			o.constitution = fval
		elseif fname == "unit_path" and raw_type(fval) == "number" then
			o.unit_path = fval
		elseif fname == "enemies_killed" and raw_type(fval) == "number" then
			local prev_k = o.enemies_killed
			o.enemies_killed = fval
			if not is_create and o.go_type == "level_entity_objective_genocide" and prev_k ~= nil and prev_k > 0 and fval == 0 then
				self.lives_events[#self.lives_events + 1] = {
					t_ms = t_ms,
					order = 3,
					kind = "genocide_reset",
					val = 2,
				}
			end
		elseif fname == "hitpoints" and raw_type(fval) == "number" then
			local prev_hp = o.hp
			o.hp = fval
			local con = o.constitution or (o.is_char and -100 or (o.unit_path and CoreUtil.ENEMY_CONSTITUTION_BY_UP[o.unit_path]) or 0)
			if not is_create and not o.dead_counted and fval <= con and (prev_hp == nil or prev_hp > con) then
				o.dead_counted = true
				if o.is_enemy then
					local bin = self:_ensure_bin(t_ms)
					bin.kills = bin.kills + 1
				elseif o.is_char then
					local pname = self.avatar_to_name[o.go_id] or self.peer_to_name[o.owner_peer]
					self:_push_marker("death", t_ms, o.go_id, pname, { go_type = o.go_type })
				end
			end
			if not is_create and o.kind == 2 and fval <= con and (prev_hp == nil or prev_hp > con) then
				self:_note_level_change(o.identifier, t_ms)
			end
		elseif fname == "firing_auto" then
			local was_auto = o.firing_auto == true
			o.firing_auto = (fval == true)
			if not is_create and o.firing_auto and (not was_auto or (t_ms - (o.last_autofire_ms or -999999)) >= CFG.AUTOFIRE_TICK_MS) then
				local bin = self:_ensure_bin(t_ms)
				bin.fires = bin.fires + 1
				o.last_autofire_ms = t_ms
			end
		elseif fname == "rounds_normalized" and raw_type(fval) == "number" then
			local prev_r = o.rounds_norm
			o.rounds_norm = fval
			if not is_create and o.firing_auto and prev_r ~= nil and fval < prev_r then
				if (t_ms - (o.last_autofire_ms or -999999)) >= CFG.AUTOFIRE_TICK_MS then
					local bin = self:_ensure_bin(t_ms)
					bin.fires = bin.fires + 1
					o.last_autofire_ms = t_ms
				end
			end
		elseif fname == "mission_state" and raw_type(fval) == "number" then
			local prev_ms = o.mission_state
			o.mission_state = fval
			local ou = self.obj_units[o.go_id]
			if is_create then
				if ou and fval == 1 then
					ou.pre_completed = true
				end
			else
				if o.kind == 2 and fval ~= 0 and (prev_ms == nil or prev_ms == 0) then
					self:_note_level_change(o.identifier, t_ms)
				end
				if o.is_objective and fval == 1 and (prev_ms == nil or prev_ms ~= 1) and not self.obj_complete_seen[o.go_id] then
					self.obj_complete_seen[o.go_id] = true
					if ou and ou.completed_ms == nil then
						ou.completed_ms = t_ms
						ou.completed_solo = (self.pm_count == 1)
					end
				end
			end
		elseif fname == "current_stage_index" and raw_type(fval) == "number" then
			local prev_st = o.stage_idx
			o.stage_idx = fval
			if not is_create and o.kind == 2 and fval > 1 and (prev_st == nil or prev_st <= 1) then
				self:_note_level_change(o.identifier, t_ms)
			end
		elseif fname == "activated" then
			local prev_act = o.activated == true
			o.activated = (fval == true)
			if not is_create and o.activated and not prev_act then
				if o.kind == 2 then
					self:_note_level_change(o.identifier, t_ms)
				end
				if o.is_extract_beacon and not self.extract_seen_go[o.go_id] then
					self.extract_seen_go[o.go_id] = true
					self:_push_marker("extract", t_ms, o.go_id, nil, { level_id = o.identifier, go_type = o.go_type })
				end
			end
		elseif fname == "shuttle_state" and raw_type(fval) == "number" then
			local prev_ss = o.shuttle_state or 0
			o.shuttle_state = fval
			if not is_create and fval > 0 and prev_ss == 0 then
				if o.kind == 2 then
					self:_note_level_change(o.identifier, t_ms)
				end
			end
			-- 【源码】lua__components__objective_extract_lz_component.lua:203,222,234
			-- shuttle_state==1 仅投放未激活信标，>=2 才真正进入撤离倒计时/穿梭机进场
			if not is_create and fval >= 2 and prev_ss < 2 then
				if o.is_extract_lz and not self.extract_seen_go[o.go_id] then
					self.extract_seen_go[o.go_id] = true
					self:_push_marker("extract", t_ms, o.go_id, nil, { level_id = o.identifier, go_type = o.go_type })
				end
			end
		elseif fname == "name" then
			local nm_str = nil
			if raw_type(fval) == "string" and fval ~= "" then
				nm_str = fval
			elseif raw_type(fval) == "table" and #fval > 0 then
				-- player_mission.name 在 .nrec 中存为 UTF-8 字节数组
				local cs = {}
				for i = 1, #fval do
					local b = fval[i]
					if raw_type(b) == "number" and b > 0 and b <= 255 then
						cs[#cs + 1] = schar(b)
					elseif b == 0 then
						break
					end
				end
				if #cs > 0 then
					nm_str = tconcat(cs)
				end
			end
			if nm_str and nm_str ~= "" then
				o.player_name = nm_str
				if o.go_type == "player_mission" then
					if raw_type(o.slot_index) == "number" and o.slot_index >= 1 and o.slot_index <= CFG.MP8_MAX_PLAYERS then
						self.slot_to_name[floor(o.slot_index)] = nm_str
					end
					if raw_type(o.owner_peer) == "string" and o.owner_peer ~= "" then
						self.peer_to_name[o.owner_peer] = nm_str
					end
				end
				if o.avatar_gid and o.avatar_gid ~= CFG.INVALID_GO_ID then
					self.avatar_to_name[o.avatar_gid] = nm_str
				end
			end
		elseif fname == "index" and raw_type(fval) == "number" then
			o.slot_index = fval
			if o.go_type == "player_mission" and fval >= 1 and fval <= CFG.MP8_MAX_PLAYERS
				and raw_type(o.player_name) == "string" and o.player_name ~= "" then
				self.slot_to_name[floor(fval)] = o.player_name
			end
		elseif fname == "avatar_unit" and raw_type(fval) == "number" then
			o.avatar_gid = fval
			if fval ~= CFG.INVALID_GO_ID then
				local nm = o.player_name or self.peer_to_name[o.owner_peer]
				if nm and nm ~= "" then
					self.avatar_to_name[fval] = nm
				end
			end
		end
	end

	-- 分帧增量扫描：传入时间预算（秒），nil/<=0 表示不限时间一次扫完
	function IntensityScanner:step(budget_sec)
		if self.done then return true, 1.0 end
		local s = self.stream
		if not s then
			self:_finalize()
			return true, 1.0
		end
		local t0 = os.clock()
		local has_budget = raw_type(budget_sec) == "number" and budget_sec > 0
		local dict = self.dict
		local watch_fields = CoreUtil.SCAN_WATCH_FIELDS
		local fire_rpcs = CoreUtil.FIRE_RPCS
		local watch_rpcs = CoreUtil.SCAN_WATCH_RPCS
		local batch = 0

		while true do
			local off = s:tell()
			if off >= self.body_end then
				self.elapsed_ms = self.elapsed_ms + (os.clock() - t0) * 1000
				self:_finalize()
				return true, 1.0
			end
			local rtype = s:read_u8()
			if not rtype or rtype == REC.FOOTER then
				self.elapsed_ms = self.elapsed_ms + (os.clock() - t0) * 1000
				self:_finalize()
				return true, 1.0
			end
			local plen = s:read_uvarint()
			if not plen then
				self.elapsed_ms = self.elapsed_ms + (os.clock() - t0) * 1000
				self:_finalize()
				return true, 1.0
			end
			local payload_end = s:tell() + plen
			if payload_end > self.body_end then
				self.elapsed_ms = self.elapsed_ms + (os.clock() - t0) * 1000
				self:_finalize()
				return true, 1.0
			end

			self.records_scanned = self.records_scanned + 1

			if rtype == REC.FRAME then
				self.cur_t_ms = s:read_uvarint() or self.cur_t_ms
				s:seek(payload_end)
			elseif rtype == REC.DICT_ADD then
				local sid = s:read_uvarint()
				local txt = s:read_raw_str()
				if sid and txt then dict[sid] = txt end
				s:seek(payload_end)
			elseif rtype == REC.GO_CREATE then
				local go_id = s:read_uvarint()
				local kind = s:read_u8()
				local go_type = s:read_str_id(dict)
				local owner_peer = s:read_str_id(dict)
				local fcnt = s:read_uvarint() or 0
				local o = {
					go_id = go_id,
					kind = kind,
					go_type = go_type,
					owner_peer = owner_peer,
					is_enemy = CoreUtil.is_enemy_go_type(go_type),
					is_char = CoreUtil.is_character_go_type(go_type),
					is_objective = CoreUtil.is_objective_go_type(go_type),
					is_extract_beacon = (go_type == "entity_extract_beacon"),
					is_extract_lz = (raw_type(go_type) == "string" and sfind(go_type, "extract_lz", 1, true) ~= nil),
				}
				self.objs[go_id] = o
				if go_type == "player_mission" then
					self.pm_count = self.pm_count + 1
				elseif go_type == "level_entity_objective_genocide" then
					self.is_genocide = true
				end
				if o.is_objective and not o.is_extract_lz then
					self.obj_units[go_id] = {
						go_id = go_id,
						kind = kind,
						go_type = go_type,
						level_id = nil,
						completed_ms = nil,
						pre_completed = false,
					}
				end
				for _ = 1, fcnt do
					local fname = s:read_str_id(dict)
					if watch_fields[fname] then
						local fval, ferr = s:read_value(dict)
						if ferr then break end
						self:_handle_go_field(o, fname, fval, true)
					else
						if not s:skip_value() then break end
					end
				end
				s:seek(payload_end)
			elseif rtype == REC.GO_UPDATE then
				local go_id = s:read_uvarint()
				local _source = s:read_u8()
				local fcnt = s:read_uvarint() or 0
				local o = self.objs[go_id]
				if o then
					for _ = 1, fcnt do
						local fname = s:read_str_id(dict)
						if watch_fields[fname] then
							local fval, ferr = s:read_value(dict)
							if ferr then break end
							self:_handle_go_field(o, fname, fval, false)
						else
							if not s:skip_value() then break end
						end
					end
				end
				s:seek(payload_end)
			elseif rtype == REC.GO_DESTROY then
				local go_id = s:read_uvarint()
				if go_id then
					local prev_o = self.objs[go_id]
					if prev_o and prev_o.go_type == "player_mission" and self.pm_count > 0 then
						self.pm_count = self.pm_count - 1
					end
					self.objs[go_id] = nil
				end
				s:seek(payload_end)
			elseif rtype == REC.RPC then
				local dir = s:read_u8()
				local tmode = s:read_u8()
				local sender = s:read_str_id(dict)
				local rname = s:read_str_id(dict)
				if fire_rpcs[rname] then
					local bin = self:_ensure_bin(self.cur_t_ms)
					bin.fires = bin.fires + 1
				elseif watch_rpcs[rname] then
					local tp_cnt = s:read_uvarint() or 0
					for _ = 1, tp_cnt do s:read_uvarint() end
					local arg_cnt = s:read_uvarint() or 0
					local a1, a2, a3, a4
					if arg_cnt >= 1 then a1 = s:read_value(dict) end
					if arg_cnt >= 2 then a2 = s:read_value(dict) end
					if rname == "rpc_on_respawn" then
						if arg_cnt >= 3 then a3 = s:read_value(dict) end
						if arg_cnt >= 4 then a4 = s:read_value(dict) end
					end
					if rname == "rpc_activate_stratagem" then
						local bin = self:_ensure_bin(self.cur_t_ms)
						bin.stratagems = bin.stratagems + 1
						-- 【源码】lua__settings__loadout_settings.lua:1371 stratagems[1].name == "stratagem_reinforce"
						if a2 == 1 then
							self:_push_marker("reinforce", self.cur_t_ms, nil, nil, nil)
						end
					elseif rname == "rpc_on_respawn" then
						if self.pm_count == 1 and raw_type(a4) == "table" and #a4 > 0
							and (self.is_server_rec or CoreUtil.should_accept_client_rpc(rname, dir, tmode)) then
							self.lives_events[#self.lives_events + 1] = {
								t_ms = self.cur_t_ms,
								order = 1,
								kind = "respawn",
							}
						end
					elseif rname == "rpc_on_mission_state_changed" and raw_type(a1) == "number" and raw_type(a2) == "number" then
						local o = self.objs[a1]
						if a2 ~= 0 and o and o.kind == 2 then
							self:_note_level_change(o.identifier, self.cur_t_ms)
						end
						if a2 == 1 and not self.obj_complete_seen[a1] then
							self.obj_complete_seen[a1] = true
							local ou = self.obj_units[a1]
							if not ou then
								ou = {
									go_id = a1,
									kind = o and o.kind or nil,
									go_type = o and o.go_type or nil,
									level_id = o and o.identifier or nil,
									completed_ms = nil,
									pre_completed = false,
								}
								self.obj_units[a1] = ou
							end
							if ou.completed_ms == nil then
								ou.completed_ms = self.cur_t_ms
								ou.completed_solo = (self.pm_count == 1)
							end
						end
					elseif rname == "rpc_animation_event" and raw_type(a1) == "number" and a2 == "ragdoll_die" then
						local o = self.objs[a1]
						if o and o.is_char and not o.dead_counted then
							o.dead_counted = true
							local pname = self.avatar_to_name[o.go_id] or self.peer_to_name[o.owner_peer]
							self:_push_marker("death", self.cur_t_ms, o.go_id, pname, { go_type = o.go_type })
						end
					elseif rname == "rpc_text_chat" and raw_type(a1) == "number" and raw_type(a2) == "string" then
						if self.is_server_rec or CoreUtil.should_accept_client_rpc(rname, dir, tmode) then
							local slot = floor(a1)
							local pname = self.slot_to_name[slot]
								or (raw_type(sender) == "string" and self.peer_to_name[sender])
								or nil
							self.chat_msgs[#self.chat_msgs + 1] = {
								t_ms = self.cur_t_ms,
								slot = slot,
								text = a2,
								sender = sender,
								name = pname,
							}
						end
					end
				end
				s:seek(payload_end)
			else
				-- KEYFRAME / GO_MIGRATE / PLAYER_META 等直接跳过
				s:seek(payload_end)
			end

			batch = batch + 1
			if has_budget and batch >= 256 then
				batch = 0
				if (os.clock() - t0) >= budget_sec then
					self.elapsed_ms = self.elapsed_ms + (os.clock() - t0) * 1000
					local span = mmax(1, self.body_end - self.body_start)
					local prog = mmin(0.99, mmax(0, (s:tell() - self.body_start) / span))
					return false, prog
				end
			end
		end
	end

	function IntensityScanner:run_all()
		self:step(0)
		return self
	end

	-- -------------------------------------------------------------------------
	-- 时间轴播放器与 Seek 引擎（ReplayPlayer）
	-- -------------------------------------------------------------------------
	local ReplayPlayer = {}
	ReplayPlayer.__index = ReplayPlayer

	local function build_peer_mapper(nrec, real_my_peer)
		local hdr = nrec.header or {}
		local raw_host = hdr.host_peer_id or ""
		local raw_local = hdr.local_peer_id or ""
		local is_server_rec = (hdr.is_server ~= false)

		-- 虚拟房主 ID：若房主为空或与本机真玩家撞车，使用 "__replay_host__"；
		-- 客机录像中若录像人自己与本机真玩家撞车（且不是房主），映射为 "__replay_self__"，绝不与房主或真玩家合并。
		local vhost
		if raw_host == "" then
			vhost = "__replay_host__"
		elseif real_my_peer and real_my_peer ~= "" and raw_host == real_my_peer then
			vhost = is_server_rec and "__replay_self__" or "__replay_host__"
		else
			vhost = raw_host
		end

		local function map_peer(raw_p)
			if not raw_p or raw_p == "" then
				return vhost
			end
			if raw_host ~= "" and raw_p == raw_host then
				return vhost
			end
			if real_my_peer and real_my_peer ~= "" and raw_p == real_my_peer then
				return "__replay_self__"
			end
			return raw_p
		end

		local peer_set = {}
		local peer_list = {}
		local function add_peer(p)
			local mp = map_peer(p)
			if not peer_set[mp] then
				peer_set[mp] = true
				peer_list[#peer_list + 1] = mp
			end
		end
		add_peer(raw_host)
		if raw_local ~= "" then
			add_peer(raw_local)
		end
		for i = 1, #nrec.roster do
			add_peer(nrec.roster[i].peer_id or nrec.roster[i].owner_peer)
		end
		return map_peer, vhost, peer_list
	end

	-- 构造客机模式下状态同步回复 RPC 的去重键与值指纹
	local function sync_rpc_slot_and_sig(rname, args, arg_count)
		local n = arg_count or #args
		local gid = args and args[1]
		local slot_key
		if rname == "rpc_stratagem_info" then
			slot_key = rname .. ":" .. tostring(gid) .. ":" .. tostring(args and args[2])
		else
			slot_key = rname .. ":" .. tostring(gid)
		end
		local parts = {}
		for i = 1, n do
			local v = args[i]
			if raw_type(v) == "table" then
				if v._nt == "v3" then
					parts[i] = sformat("v3:%.3f,%.3f,%.3f", v.x or 0, v.y or 0, v.z or 0)
				elseif v._nt == "q" then
					parts[i] = sformat("q:%.3f,%.3f,%.3f,%.3f", v.x or 0, v.y or 0, v.z or 0, v.w or 0)
				elseif v._nt == "v2" then
					parts[i] = sformat("v2:%.3f,%.3f", v.x or 0, v.y or 0)
				else
					local sub = {}
					for j = 1, #v do sub[j] = tostring(v[j]) end
					parts[i] = "[" .. tconcat(sub, ",") .. "]"
				end
			else
				parts[i] = tostring(v)
			end
		end
		return slot_key, tconcat(parts, "|")
	end

	function ReplayPlayer.new(nrec, opts)
		opts = opts or {}
		local real_my_peer = opts.real_my_peer or "__local_spectator__"
		local map_peer, vhost, peer_list = build_peer_mapper(nrec, real_my_peer)
		local is_server_rec = not (nrec.header and nrec.header.is_server == false)
		local vsession = VirtualGameSession.new({
			host_peer = vhost,
			my_peer = real_my_peer,
			peer_list = peer_list,
			fields_arrays = opts.fields_arrays,
			field_types = opts.field_types,
			materialize = opts.materialize,
			default_for_type = opts.default_for_type,
		})
		nrec:seek_to_body_start()
		return setmetatable({
			nrec = nrec,
			is_server_rec = is_server_rec,
			vsession = vsession,
			adapter = opts.adapter or {},
			map_peer = map_peer,
			virtual_host_peer = vhost,
			peer_list = peer_list,
			time_ms = 0,
			duration_ms = nrec.duration_ms or 0,
			stream_t_ms = 0,
			stream_frame = 0,
			pending_frame = nil,
			paused = false,
			speed_idx = CFG.SPEED_DEFAULT_IDX,
			speed = CFG.SPEED_STEPS[CFG.SPEED_DEFAULT_IDX],
			ended = false,
			is_seeking = false,
			mission_outcome = nil, -- nil / "COMPLETED" / "FAILED"
			last_camera_pos = nil,
			live_destroyed_levels = {}, -- [level_id] = true
			level_first_change_ms = {}, -- [level_id] = 首次单向变化时刻（ms）
			_client_sync_cache = {}, -- 客机模式状态同步回复去重表：[slot_key] = last_sig
			stats = {
				records_consumed = 0,
				go_created = 0,
				go_updated = 0,
				go_update_orphan = 0,
				go_destroyed = 0,
				go_migrated = 0,
				rpc_dispatched = 0,
				rpc_blocked = 0,
				rpc_client_to_dropped = 0,
				rpc_client_deduped = 0,
				rpc_client_master_only = 0,
				seeks = 0,
			},
		}, ReplayPlayer)
	end

	-- 客机录像专用 RPC 方向过滤与同值去重（房主录像不调用，保持原路径零变更）
	-- 返回: allow(bool), drop_reason(nil | "to_drop" | "dedup" | "master_only")
	function ReplayPlayer:filter_client_rpc(rec, is_seek)
		local rname = rec.rpc_name
		local dir = rec.direction
		local tmode = rec.target_mode
		local allow, drop_reason = CoreUtil.should_accept_client_rpc(rname, dir, tmode)
		if not allow then
			return false, drop_reason
		end
		if dir == 0 and not is_seek and CLIENT_DIR0_TO_ALLOW[rname] then
			local skey, sig = sync_rpc_slot_and_sig(rname, rec.args, rec.arg_count)
			if tmode == TMODE.TO and self._client_sync_cache[skey] == sig then
				return false, "dedup"
			end
			self._client_sync_cache[skey] = sig
		end
		return true, nil
	end

	function ReplayPlayer:set_level_first_changes(tbl)
		if raw_type(tbl) ~= "table" then return end
		for lid, t_ms in pairs(tbl) do
			if raw_type(lid) == "number" and raw_type(t_ms) == "number" then
				local prev = self.level_first_change_ms[lid]
				if prev == nil or t_ms < prev then
					self.level_first_change_ms[lid] = t_ms
				end
			end
		end
	end

	function ReplayPlayer:note_level_change(lid, t_ms)
		if raw_type(lid) ~= "number" then return end
		local tm = raw_type(t_ms) == "number" and t_ms or self.stream_t_ms
		local prev = self.level_first_change_ms[lid]
		if prev == nil or tm < prev then
			self.level_first_change_ms[lid] = tm
		end
		if self.adapter and self.adapter.on_level_dirty then
			self.adapter.on_level_dirty(lid, tm)
		end
	end

	function ReplayPlayer:close()
		if self.nrec then
			self.nrec:close()
			self.nrec = nil
		end
	end

	function ReplayPlayer:set_speed(new_speed)
		if raw_type(new_speed) ~= "number" or new_speed ~= new_speed then
			return
		end
		if new_speed < CFG.SPEED_MIN then new_speed = CFG.SPEED_MIN end
		if new_speed > CFG.SPEED_MAX then new_speed = CFG.SPEED_MAX end
		self.speed = new_speed
	end

	function ReplayPlayer:step_speed(delta)
		local idx = self.speed_idx + delta
		if idx < 1 then idx = 1 end
		if idx > #CFG.SPEED_STEPS then idx = #CFG.SPEED_STEPS end
		self.speed_idx = idx
		self.speed = CFG.SPEED_STEPS[idx]
		return self.speed
	end

	-- 辅助：二分查找 <= target_ms 的最后一个关键帧
	function ReplayPlayer:find_keyframe_index(target_ms)
		local kfs = self.nrec.kf_index
		local n = #kfs
		if n == 0 or target_ms < kfs[1].t_ms then
			return nil
		end
		local lo, hi = 1, n
		local best = 1
		while lo <= hi do
			local mid = floor((lo + hi) / 2)
			if kfs[mid].t_ms <= target_ms then
				best = mid
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
		return best, kfs[best]
	end

	-- 正常播放单条记录分发
	function ReplayPlayer:apply_record_live(rtype, rec)
		local vs = self.vsession
		local ad = self.adapter
		local st = self.stats
		st.records_consumed = st.records_consumed + 1

		if rtype == REC.GO_CREATE then
			local owner = self.map_peer(rec.owner_peer)
			vs:replay_create(rec.go_id, rec.kind, rec.go_type, owner, rec.fields)
			st.go_created = st.go_created + 1
			if ad.on_go_created then
				ad.on_go_created(rec.go_id, owner, rec.kind, rec.go_type)
			end
		elseif rtype == REC.GO_UPDATE then
			local prev_obj = vs.objects[rec.go_id]
			local check_lvl = prev_obj and prev_obj.kind == 2 and prev_obj.fields and prev_obj.fields.identifier
			local ok_upd = vs:replay_update(rec.go_id, rec.updates)
			if not ok_upd then
				st.go_update_orphan = st.go_update_orphan + 1
			end
			st.go_updated = st.go_updated + 1
			if check_lvl then
				for i = 1, #rec.updates do
					local pair = rec.updates[i]
					local fn, fv = pair[1], pair[2]
					if (fn == "mission_state" and raw_type(fv) == "number" and fv ~= 0)
						or (fn == "current_stage_index" and raw_type(fv) == "number" and fv > 1)
						or (fn == "activated" and fv == true)
						or (fn == "shuttle_state" and raw_type(fv) == "number" and fv > 0)
						or (fn == "hitpoints" and raw_type(fv) == "number" and fv <= CoreUtil.shadow_constitution(prev_obj)) then
						self:note_level_change(check_lvl, self.stream_t_ms)
						break
					end
				end
			end
			if ad.on_go_updated then
				ad.on_go_updated(rec.go_id, rec.updates)
			end
		elseif rtype == REC.GO_MIGRATE then
			local new_owner = self.map_peer(rec.new_owner_peer)
			vs:replay_migrate(rec.go_id, new_owner)
			st.go_migrated = st.go_migrated + 1
		elseif rtype == REC.GO_DESTROY then
			local destroyer = self.map_peer(rec.destroyer_peer)
			if ad.on_go_destroyed then
				ad.on_go_destroyed(rec.go_id, destroyer)
			end
			vs:replay_destroy(rec.go_id)
			if not self.is_server_rec and next(self._client_sync_cache) ~= nil then
				local pfx = ":" .. tostring(rec.go_id)
				local pfx2 = pfx .. ":"
				for k in pairs(self._client_sync_cache) do
					if ssub(k, -#pfx) == pfx or sfind(k, pfx2, 1, true) then
						self._client_sync_cache[k] = nil
					end
				end
			end
			st.go_destroyed = st.go_destroyed + 1
		elseif rtype == REC.RPC then
			local rname = rec.rpc_name
			local rcls = classify_rpc(rname)
			if rcls == "block" then
				st.rpc_blocked = st.rpc_blocked + 1
				return
			end
			local sender = self.map_peer(rec.sender_peer)
			if rcls == "mission_done" then
				local completed = rec.args[1] and true or false
				self.mission_outcome = completed and "COMPLETED" or "FAILED"
				if ad.on_mission_done then
					ad.on_mission_done(completed, sender)
				end
				st.rpc_dispatched = st.rpc_dispatched + 1
				return
			end
			if not self.is_server_rec then
				local allow, reason = self:filter_client_rpc(rec, false)
				if not allow then
					if reason == "to_drop" then
						st.rpc_client_to_dropped = st.rpc_client_to_dropped + 1
					elseif reason == "dedup" then
						st.rpc_client_deduped = st.rpc_client_deduped + 1
					else
						st.rpc_client_master_only = st.rpc_client_master_only + 1
					end
					return
				end
			end
			if rname == "rpc_sync_deleted_level_entity" then
				local lid = rec.args[1]
				if raw_type(lid) == "number" then
					self.live_destroyed_levels[lid] = true
				end
			elseif rname == "rpc_on_mission_state_changed" then
				local gid, ms = rec.args[1], rec.args[2]
				if raw_type(gid) == "number" and raw_type(ms) == "number" and ms ~= 0 then
					local obj = vs.objects[gid]
					if obj and obj.kind == 2 and obj.fields and raw_type(obj.fields.identifier) == "number" then
						self:note_level_change(obj.fields.identifier, self.stream_t_ms)
					end
				end
			end
			st.rpc_dispatched = st.rpc_dispatched + 1
			if ad.on_rpc then
				ad.on_rpc(rname, sender, rec.args, rec.arg_count)
			end
		elseif rtype == REC.HB_STATE and raw_type(rec) == "table" then
			if raw_type(rec.perks) == "table" then
				for i = 1, #rec.perks do
					local pe = rec.perks[i]
					if raw_type(pe) == "table" and raw_type(pe.peer_id) == "string" and pe.peer_id ~= "" then
						pe.mapped_peer = self.map_peer(pe.peer_id)
					end
				end
			end
			self.current_hb_state = rec
			if ad.on_hb_state then
				ad.on_hb_state(rec)
			end
		end
	end

	-- 推进时钟并消费直到 replay.time_ms 的全部记录
	function ReplayPlayer:step(dt_sec)
		if self.paused or self.ended or not self.nrec then
			return 0
		end
		local d = raw_type(dt_sec) == "number" and dt_sec or 0
		if d < 0 then d = 0 end
		if d > CFG.MAX_FRAME_DT then d = CFG.MAX_FRAME_DT end

		self.time_ms = self.time_ms + d * 1000 * self.speed
		return self:pump_until(self.time_ms)
	end

	function ReplayPlayer:pump_until(limit_ms)
		local nrec = self.nrec
		if not nrec then return 0 end
		local consumed = 0

		-- 先处理上次停在未来的帧锚点
		if self.pending_frame then
			if self.pending_frame.t_ms > limit_ms then
				return 0
			end
			self.stream_t_ms = self.pending_frame.t_ms
			self.stream_frame = self.pending_frame.frame
			self.pending_frame = nil
		end

		while consumed < CFG.MAX_RECORDS_PER_FRAME do
			local rtype, rec, _off, _next = nrec:read_next_record(true)
			if not rtype then
				if rec then
					error("读取 .nrec 记录失败: " .. tostring(rec))
				end
				-- 到达录像末尾，自动暂停在最后一刻供用户回拖
				if self.duration_ms > 0 and self.time_ms < self.duration_ms then
					self.time_ms = self.duration_ms
				end
				self.ended = true
				self.paused = true
				break
			end
			if rtype == REC.FRAME then
				if rec.t_ms > limit_ms then
					self.pending_frame = rec
					break
				end
				self.stream_t_ms = rec.t_ms
				self.stream_frame = rec.frame
			elseif rtype == REC.DICT_ADD or rtype == REC.KEYFRAME or rtype == REC.PLAYER_META then
				-- DICT_ADD 已在 read_next_record 内更新，KEYFRAME/PLAYER_META 顺序播放跳过
			else
				self:apply_record_live(rtype, rec)
			end
			consumed = consumed + 1
		end
		return consumed
	end

	-- 辅助：判断影值中目标角色/实体是否存活（统一走 CoreUtil.is_target_alive_in_shadow）
	local function is_target_alive_in_shadow(obj)
		return CoreUtil.is_target_alive_in_shadow(obj)
	end

	-- 统一前/后 Seek：二分关键帧 → 纯内存快进到 target_ms → 一次性 3D 差量同步 → 补发 Section 2 + 状态 RPC
	function ReplayPlayer:seek(target_ms)
		if not self.nrec then return false end
		if target_ms < 0 then target_ms = 0 end
		if self.duration_ms > 0 and target_ms > self.duration_ms then
			target_ms = self.duration_ms
		end
		target_ms = floor(target_ms + 0.5)

		self.is_seeking = true
		self.stats.seeks = self.stats.seeks + 1
		self._client_sync_cache = {}

		-- 1) 二分查找 <= target_ms 的最近关键帧
		local _kf_idx, kf_entry = self:find_keyframe_index(target_ms)
		local target_objs = {}
		local s2 = {
			destroyed_levels = {},
			found_hidden = {},
			stratagem_infos = {},
			grenade_infos = {},
			mission_states = {},
			anim_states = {},
			extract_countdowns = {},
			fortify_states = {},
			patrol_hud = {},
			pg_time = nil,
			respawn_pos = nil,
			camera_pos = nil,
		}
		local cur_t_ms = 0
		local cur_frame = 0

		if kf_entry then
			local kf, kerr = self.nrec:read_keyframe_at(kf_entry.file_offset)
			if not kf then
				self.is_seeking = false
				error("Seek 解码关键帧失败: " .. tostring(kerr))
			end
			for gid, obj in pairs(kf.objects) do
				local f = obj.fields
				target_objs[gid] = {
					go_id = obj.go_id,
					kind = obj.kind,
					go_type = obj.go_type,
					owner_peer = self.map_peer(obj.owner_peer),
					fields = f,
					create_ms = kf.t_ms,
					from_kf = true,
					armed_ms = (f and f.armed == true) and kf.t_ms or nil,
					collided_ms = (f and f.has_collided == true) and kf.t_ms or nil,
				}
			end
			s2 = kf.s2
			cur_t_ms = kf.t_ms
			cur_frame = kf.frame
		else
			self.nrec:seek_to_body_start()
		end

		-- 将 s2 转成方便快进增量覆写的索引结构
		local dl_set = {}
		for i = 1, #s2.destroyed_levels do
			dl_set[s2.destroyed_levels[i]] = true
		end
		local found_hidden = s2.found_hidden
		local strat_map = {} -- [gid][slot_i] = entry
		for i = 1, #s2.stratagem_infos do
			local e = s2.stratagem_infos[i]
			strat_map[e.go_id] = strat_map[e.go_id] or {}
			strat_map[e.go_id][e.slot_index] = e
		end
		local gren_map = {} -- [gid] = path
		for i = 1, #s2.grenade_infos do
			local e = s2.grenade_infos[i]
			gren_map[e.go_id] = e.grenade_path
		end
		local mstate_map = {} -- [gid] = mission_state_int
		for i = 1, #s2.mission_states do
			local e = s2.mission_states[i]
			mstate_map[e.go_id] = e.mission_state
		end
		local anim_map = {} -- [gid] = anim_state_array
		for i = 1, #s2.anim_states do
			local e = s2.anim_states[i]
			anim_map[e.go_id] = e.anim_state
		end
		local extract_map = {} -- [gid] = { timer, total_time }
		for i = 1, #s2.extract_countdowns do
			local e = s2.extract_countdowns[i]
			extract_map[e.go_id] = { timer = e.timer, total_time = e.total_time }
		end
		local fortify_map = {} -- [gid] = { wave, cap_ms, all_waves, autodrop }
		for i = 1, #s2.fortify_states do
			local e = s2.fortify_states[i]
			fortify_map[e.go_id] = e
		end
		local patrol_hud = s2.patrol_hud
		local pg_time = s2.pg_time
		local respawn_pos = s2.respawn_pos
		local camera_pos = s2.camera_pos

		-- 快进区间内其它 A 类状态 RPC 追踪表
		local ff_seats = {} -- [passenger_gid] = { sender, vehicle_gid, passenger_gid, seat_idx }
		local ff_seat_locks = {} -- [vehicle_gid .. ":" .. seat_idx] = { sender, args, n }
		local ff_unit_latest = {} -- [rpc_name .. ":" .. gid] = { rname, sender, gid, args, n }
		local ff_shield_walls = {} -- [gid] = { sender, args, n }
		local ff_reset_beacons = {} -- [gid] = sender
		local ff_boss_activated = nil
		local ff_mission_outcome = nil
		local ff_patrol_rpc = nil -- 若快进区间出现 rpc_patrol_positions，优先用原包

		-- 2) 纯 Lua 内存快进 kf -> target_ms（零 3D 实体折腾）
		local pending_frame = nil
		local hit_eof = false
		local ff_hb_state = nil
		while true do
			local rtype, rec = self.nrec:read_next_record(true)
			if not rtype then
				if rec then
					self.is_seeking = false
					error("Seek 快进读取失败: " .. tostring(rec))
				end
				hit_eof = true
				break
			end
			if rtype == REC.FRAME then
				if rec.t_ms > target_ms then
					pending_frame = rec
					break
				end
				cur_t_ms = rec.t_ms
				cur_frame = rec.frame
			elseif rtype == REC.GO_CREATE then
				local rf = rec.fields
				target_objs[rec.go_id] = {
					go_id = rec.go_id,
					kind = rec.kind,
					go_type = rec.go_type,
					owner_peer = self.map_peer(rec.owner_peer),
					fields = rf,
					create_ms = cur_t_ms,
					from_kf = false,
					armed_ms = (rf and rf.armed == true) and cur_t_ms or nil,
					collided_ms = (rf and rf.has_collided == true) and cur_t_ms or nil,
				}
			elseif rtype == REC.GO_UPDATE then
				local obj = target_objs[rec.go_id]
				if obj then
					local f = obj.fields
					for i = 1, #rec.updates do
						local pair = rec.updates[i]
						local k, v = pair[1], pair[2]
						f[k] = v
						if k == "armed" then
							if v == true then
								if obj.armed_ms == nil then obj.armed_ms = cur_t_ms end
							else
								obj.armed_ms = nil
							end
						elseif k == "has_collided" then
							if v == true then
								if obj.collided_ms == nil then obj.collided_ms = cur_t_ms end
							else
								obj.collided_ms = nil
							end
						end
					end
				end
			elseif rtype == REC.GO_MIGRATE then
				local obj = target_objs[rec.go_id]
				if obj then
					obj.owner_peer = self.map_peer(rec.new_owner_peer)
				end
			elseif rtype == REC.GO_DESTROY then
				local gid = rec.go_id
				target_objs[gid] = nil
				strat_map[gid] = nil
				gren_map[gid] = nil
				mstate_map[gid] = nil
				anim_map[gid] = nil
				extract_map[gid] = nil
				fortify_map[gid] = nil
				ff_seats[gid] = nil
				ff_shield_walls[gid] = nil
			elseif rtype == REC.HB_STATE and raw_type(rec) == "table" then
				if raw_type(rec.perks) == "table" then
					for i = 1, #rec.perks do
						local pe = rec.perks[i]
						if raw_type(pe) == "table" and raw_type(pe.peer_id) == "string" and pe.peer_id ~= "" then
							pe.mapped_peer = self.map_peer(pe.peer_id)
						end
					end
				end
				ff_hb_state = rec
			elseif rtype == REC.RPC then
				local rname = rec.rpc_name
				local rcls = classify_rpc(rname)
				local sender = self.map_peer(rec.sender_peer)
				local a = rec.args
				local skip_client = false
				if not self.is_server_rec and rcls ~= "block" and rcls ~= "mission_done" then
					local allow = self:filter_client_rpc(rec, true)
					if not allow then
						skip_client = true
					end
				end
				if skip_client then
					-- 客机模式非白名单单发/纯 master RPC，快进阶段同样忽略
				elseif rcls == "mission_done" then
					ff_mission_outcome = (a[1] and true or false) and "COMPLETED" or "FAILED"
				elseif rcls == "state" then
					if rname == "rpc_stratagem_info" and raw_type(a[1]) == "number" then
						local gid, slot_i = a[1], a[2] or 1
						strat_map[gid] = strat_map[gid] or {}
						strat_map[gid][slot_i] = {
							go_id = gid, slot_index = slot_i,
							stratagem_id = a[3] or 0, upgrade_value = a[4] or 0,
							cooldown_timer = a[5] or 0,
						}
					elseif rname == "rpc_grenade_info" and raw_type(a[1]) == "number" then
						gren_map[a[1]] = a[2] or ""
					elseif rname == "rpc_on_mission_state_changed" and raw_type(a[1]) == "number" then
						mstate_map[a[1]] = a[2] or 0
					elseif rname == "rpc_animation_state" and raw_type(a[1]) == "number" then
						anim_map[a[1]] = a[2]
					elseif rname == "rpc_extraction_countdown" and raw_type(a[1]) == "number" then
						extract_map[a[1]] = { timer = a[2] or 0, total_time = a[3] or 0 }
						ff_reset_beacons[a[1]] = nil
					elseif rname == "rpc_reset_beacon" and raw_type(a[1]) == "number" then
						extract_map[a[1]] = nil
						ff_reset_beacons[a[1]] = sender
					elseif rname == "rpc_update_objectve" and raw_type(a[1]) == "number" then
						local fe = fortify_map[a[1]] or { go_id = a[1], autodrop_time_left = 0 }
						fe.current_wave = a[2] or 0
						fe.capture_time_left_ms = a[3] or 0
						fe.all_waves_spawned = a[4] and true or false
						fortify_map[a[1]] = fe
					elseif rname == "rpc_update_autodrop_time_left" and raw_type(a[1]) == "number" then
						local fe = fortify_map[a[1]] or { go_id = a[1], current_wave = 0, capture_time_left_ms = 0, all_waves_spawned = false }
						fe.autodrop_time_left = a[2] or 0
						fortify_map[a[1]] = fe
					elseif rname == "rpc_patrol_positions" then
						ff_patrol_rpc = { sender = sender, args = a, n = rec.arg_count }
					elseif rname == "rpc_sync_deleted_level_entity" and raw_type(a[1]) == "number" then
						dl_set[a[1]] = true
					elseif rname == "rpc_sync_found_hidden_objectives" and raw_type(a[1]) == "table" then
						found_hidden = a[1]
					elseif rname == "rpc_set_time_elapsed" and raw_type(a[1]) == "number" then
						pg_time = a[1]
					elseif rname == "rpc_on_spawn_position_info" and a[1] then
						respawn_pos = a[1]
					elseif rname == "rpc_on_enter_seat" and raw_type(a[2]) == "number" then
						ff_seats[a[2]] = { sender = sender, args = a, n = rec.arg_count, vehicle_gid = a[1], passenger_gid = a[2] }
					elseif rname == "rpc_on_exit_seat" and raw_type(a[2]) == "number" then
						ff_seats[a[2]] = nil
					elseif rname == "rpc_set_seat_locked" and raw_type(a[1]) == "number" then
						ff_seat_locks[tostring(a[1]) .. ":" .. tostring(a[2])] = { sender = sender, gid = a[1], args = a, n = rec.arg_count }
					elseif rname == "rpc_shield_wall_create" and raw_type(a[1]) == "number" then
						ff_shield_walls[a[1]] = { sender = sender, args = a, n = rec.arg_count }
					elseif rname == "rpc_shield_wall_destroy" and raw_type(a[1]) == "number" then
						ff_shield_walls[a[1]] = nil
					elseif rname == "rpc_on_boss_activated" then
						ff_boss_activated = sender
					elseif raw_type(a[1]) == "number" then
						ff_unit_latest[rname .. ":" .. tostring(a[1])] = {
							rname = rname, sender = sender, gid = a[1], args = a, n = rec.arg_count,
						}
					end
				end
			end
		end

		-- 3) 一次性 3D 世界差量同步（Reconcile）
		local ad = self.adapter
		local vs = self.vsession
		if ad.on_prepare_seek then
			ad.on_prepare_seek(target_ms, cur_t_ms)
		end

		-- 3a) 先决定哪些旧对象需要销毁/重建（先销毁 parented 再销毁其他，降低父子引用警告）
		local to_destroy = {}
		local reused = {}
		local level_to_recover = {} -- [lid] = true（仅收集确实需往回恢复的脏关卡实体，避免白换）
		local function level_needs_recovery(new_obj)
			local lid = new_obj and new_obj.fields and new_obj.fields.identifier
			if raw_type(lid) ~= "number" then return false, nil end
			local dirty = (ad.is_level_dirty and ad.is_level_dirty(lid))
				or (ad.is_level_wrecked and ad.is_level_wrecked(lid))
			if not dirty then return false, lid end
			local first_ms = self.level_first_change_ms[lid]
			if first_ms ~= nil then
				return target_ms < first_ms, lid
			end
			return CoreUtil.is_target_level_intact(new_obj), lid
		end

		for gid, old_obj in pairs(vs.objects) do
			local new_obj = target_objs[gid]
			local need_recreate = false
			if not new_obj then
				need_recreate = true
			elseif old_obj.go_type ~= new_obj.go_type or old_obj.kind ~= new_obj.kind then
				need_recreate = true
			elseif old_obj.kind == 1 or old_obj.kind == 3 then
				if old_obj.fields.unit_path ~= new_obj.fields.unit_path then
					need_recreate = true
				elseif is_target_alive_in_shadow(new_obj) and ad.is_unit_dead_for_revive and ad.is_unit_dead_for_revive(gid, new_obj) then
					-- 动态实体之前死了（actor/mesh/动画已破坏），或敌怪此前已断带/倒地而目标时刻恢复到 hp > 0（无 on_revive 还原），重建全新单位
					need_recreate = true
				end
			elseif old_obj.kind == 2 then
				if old_obj.fields.identifier ~= new_obj.fields.identifier then
					need_recreate = true
				else
					local do_rec, lid = level_needs_recovery(new_obj)
					if do_rec and lid then
						-- 关卡实体此前已发生单向变化/变残骸，往回拖到首次变化之前时销毁挂接组件并原地换新
						need_recreate = true
						level_to_recover[lid] = true
					end
				end
			end
			if need_recreate then
				to_destroy[#to_destroy + 1] = { gid = gid, kind = old_obj.kind }
			else
				reused[gid] = true
			end
		end

		-- 也检查目标态中将要新建的关卡实体：若其当前底层 unit 已脏且目标时刻在首次变化前，一并换新
		for _, new_obj in pairs(target_objs) do
			if new_obj.kind == 2 then
				local do_rec, lid = level_needs_recovery(new_obj)
				if do_rec and lid then
					level_to_recover[lid] = true
				end
			end
		end

		-- parented(3) 先销毁，其次 dynamic(1)，再 level(2)，最后 pre_defined(0)
		local destroy_order = { [3] = 1, [1] = 2, [2] = 3, [0] = 4 }
		tsort(to_destroy, function(a, b)
			local oa, ob = destroy_order[a.kind] or 5, destroy_order[b.kind] or 5
			if oa ~= ob then return oa < ob end
			return a.gid < b.gid
		end)
		for i = 1, #to_destroy do
			local gid = to_destroy[i].gid
			if ad.on_go_destroyed then
				ad.on_go_destroyed(gid, self.virtual_host_peer)
			end
			vs:replay_destroy(gid)
		end

		-- 3b) 同步关卡实体隐藏集合：先恢复不再处于 dl_set 的关卡实体
		if ad.on_restore_level then
			for lid in pairs(self.live_destroyed_levels) do
				if not dl_set[lid] then
					ad.on_restore_level(lid)
				end
			end
		end
		-- 对在目标时刻早于首次单向变化且已脏的关卡实体按需原地换新（不白换）
		local recover_fn = ad.on_recover_level_unit or ad.on_recover_wrecked_level
		if recover_fn then
			for lid in pairs(level_to_recover) do
				recover_fn(lid)
			end
		end

		-- 3b2) 要新建的、目标时刻已死的敌人：先按活的建（血量用哨兵值），过两帧再把真实血量推给游戏，
		-- 让原版按"刚被打死"的正常流程倒地。直接按死的建，原版的倒地动作在新单位上不生效
		-- （2026-11-27 实测：站立姿势不动，录像销毁时才消失）。只在实机适配层提供 defer_dead_kill 时启用。
		local deferred_kills = nil
		if ad.defer_dead_kill then
			for gid, obj in pairs(target_objs) do
				if not reused[gid] and CoreUtil.is_target_dead_in_shadow(obj) and ad.defer_dead_kill(obj) then
					deferred_kills = deferred_kills or {}
					deferred_kills[#deferred_kills + 1] = { go_id = gid, hp = obj.fields.hitpoints }
					obj.fields.hitpoints = CFG.SEEK_ALIVE_HP_SENTINEL
				end
			end
		end

		-- 3c) 将 VirtualGameSession 替换为目标态（全量置 dirty）
		vs:replay_replace_all(target_objs)

		-- 3d) 补建缺失实体（严格按依赖顺序：0 pre_defined → 2 level → 1 宿主 dynamic → 1 挂载装备/武器 dynamic → 3 parented）
		local function seek_create_rank(obj)
			local k = obj.kind
			if k == 0 then return 1 end
			if k == 2 then return 2 end
			if k == 1 then
				local f = obj.fields
				if f and (f.wielder ~= nil or f.owner_unit ~= nil) then
					return 4
				end
				return 3
			end
			if k == 3 then return 5 end
			return 6
		end
		local to_create = {}
		for gid, obj in pairs(target_objs) do
			if not reused[gid] then
				to_create[#to_create + 1] = obj
			end
		end
		tsort(to_create, function(a, b)
			local oa, ob = seek_create_rank(a), seek_create_rank(b)
			if oa ~= ob then return oa < ob end
			return a.go_id < b.go_id
		end)
		for i = 1, #to_create do
			local obj = to_create[i]
			-- 若该关卡实体此前被隐藏，先恢复显示再 mirror
			if obj.kind == 2 and obj.fields.identifier and ad.on_restore_level then
				ad.on_restore_level(obj.fields.identifier)
			end
			if ad.on_go_created then
				ad.on_go_created(obj.go_id, obj.owner_peer, obj.kind, obj.go_type)
			end
		end

		-- 3e) 对复用的存活实体立即对齐位姿并强制刷新字段（传入完整 fields 表以同时兼容 position_x/y/z、rotation_angle 等标量字段）
		if ad.on_unit_pose_snap then
			for gid in pairs(reused) do
				local obj = vs.objects[gid]
				if obj then
					ad.on_unit_pose_snap(gid, obj.fields)
				end
			end
		end

		-- 4) 应用 Section 2 补发状态与快进累积的 A 类状态 RPC
		self.live_destroyed_levels = {}
		for lid in pairs(dl_set) do
			self.live_destroyed_levels[lid] = true
			if ad.on_sync_deleted_level then
				ad.on_sync_deleted_level(lid)
			elseif ad.on_rpc then
				ad.on_rpc("rpc_sync_deleted_level_entity", self.virtual_host_peer, { lid }, 1)
			end
		end

		if ad.on_rpc then
			local vh = self.virtual_host_peer
			if found_hidden and #found_hidden > 0 then
				ad.on_rpc("rpc_sync_found_hidden_objectives", vh, { found_hidden }, 1)
			end
			if pg_time ~= nil then
				ad.on_rpc("rpc_set_time_elapsed", vh, { floor(pg_time + 0.5), 0 }, 2)
			end
			if respawn_pos then
				ad.on_rpc("rpc_on_spawn_position_info", vh, { respawn_pos }, 1)
			end
			if ff_patrol_rpc then
				ad.on_rpc("rpc_patrol_positions", ff_patrol_rpc.sender, ff_patrol_rpc.args, ff_patrol_rpc.n)
			elseif patrol_hud and #patrol_hud > 0 then
				local ppos, pamt = {}, {}
				for i = 1, #patrol_hud do
					local ph = patrol_hud[i]
					ppos[i] = { ph.x, ph.y }
					pamt[i] = ph.amount or 1
				end
				ad.on_rpc("rpc_patrol_positions", vh, { ppos, pamt }, 2)
			end
			for gid, slots in pairs(strat_map) do
				local tobj = target_objs[gid]
				if tobj then
					local s_peer = tobj.owner_peer or vh
					for slot_i, e in pairs(slots) do
						local cd_int = mmin(1023, mmax(0, floor((e.cooldown_timer or 0) + 0.5)))
						ad.on_rpc("rpc_stratagem_info", s_peer, { gid, slot_i, e.stratagem_id, e.upgrade_value, cd_int }, 5)
					end
				end
			end
			for gid, gpath in pairs(gren_map) do
				local tobj = target_objs[gid]
				if tobj and gpath ~= "" then
					ad.on_rpc("rpc_grenade_info", tobj.owner_peer or vh, { gid, gpath }, 2)
				end
			end
			for gid, ms in pairs(mstate_map) do
				local tobj = target_objs[gid]
				if tobj then
					ad.on_rpc("rpc_on_mission_state_changed", tobj.owner_peer or vh, { gid, ms }, 2)
				end
			end
			for gid, astate in pairs(anim_map) do
				-- 目标态已死亡的单位绝不补发死前关键帧的站立/移动动画，避免把尸体拉回站立
				local tobj = target_objs[gid]
				if tobj and astate and not CoreUtil.is_target_dead_in_shadow(tobj) then
					ad.on_rpc("rpc_animation_state", tobj.owner_peer or vh, { gid, astate }, 2)
				end
			end
			for gid, ec in pairs(extract_map) do
				local tobj = target_objs[gid]
				if tobj then
					local t_int = mmin(127, mmax(0, floor((ec.timer or 0) + 0.5)))
					local tot_int = mmin(127, mmax(0, floor((ec.total_time or 0) + 0.5)))
					ad.on_rpc("rpc_extraction_countdown", tobj.owner_peer or vh, { gid, t_int, tot_int }, 3)
				end
			end
			for gid, sender in pairs(ff_reset_beacons) do
				if target_objs[gid] then
					ad.on_rpc("rpc_reset_beacon", sender, { gid }, 1)
				end
			end
			for gid, fe in pairs(fortify_map) do
				local tobj = target_objs[gid]
				if tobj then
					local s_peer = tobj.owner_peer or vh
					ad.on_rpc("rpc_update_objectve", s_peer, { gid, fe.current_wave or 0, fe.capture_time_left_ms or 0, fe.all_waves_spawned and true or false }, 4)
					if fe.autodrop_time_left and fe.autodrop_time_left > 0 then
						ad.on_rpc("rpc_update_autodrop_time_left", s_peer, { gid, floor(fe.autodrop_time_left + 0.5) }, 2)
					end
				end
			end
			for _, seat in pairs(ff_seats) do
				if target_objs[seat.vehicle_gid] and target_objs[seat.passenger_gid] then
					ad.on_rpc("rpc_on_enter_seat", seat.sender, seat.args, seat.n)
				end
			end
			for _, sl in pairs(ff_seat_locks) do
				if target_objs[sl.gid] then
					ad.on_rpc("rpc_set_seat_locked", sl.sender, sl.args, sl.n)
				end
			end
			for gid, sw in pairs(ff_shield_walls) do
				if target_objs[gid] then
					ad.on_rpc("rpc_shield_wall_create", sw.sender, sw.args, sw.n)
				end
			end
			for _, item in pairs(ff_unit_latest) do
				if target_objs[item.gid] then
					ad.on_rpc(item.rname, item.sender, item.args, item.n)
				end
			end
			if ff_boss_activated then
				ad.on_rpc("rpc_on_boss_activated", ff_boss_activated, {}, 0)
			end
		end

		-- 4b) 同步目标时刻已死亡实体的静默尸体状态（不播惨叫与血花）+ 同步任务物件/右上角任务列表回退
		if ad.on_sync_dead_units then
			local dead_targets = {}
			for gid, obj in pairs(target_objs) do
				if CoreUtil.is_target_dead_in_shadow(obj) then
					dead_targets[#dead_targets + 1] = {
						go_id = gid,
						go_type = obj.go_type,
						kind = obj.kind,
						hp = obj.fields and obj.fields.hitpoints,
						reused = reused[gid] == true,
					}
				end
			end
			if #dead_targets > 0 then
				ad.on_sync_dead_units(dead_targets)
			end
		end

		if deferred_kills and ad.on_deferred_kills then
			ad.on_deferred_kills(deferred_kills)
		end

		if ad.on_sync_objectives_after_seek then
			ad.on_sync_objectives_after_seek(target_objs, mstate_map)
		end

		-- 5) 更新时钟与状态标志，通知镜头瞬移对齐
		self.time_ms = target_ms
		self.stream_t_ms = cur_t_ms
		self.stream_frame = cur_frame
		self.pending_frame = pending_frame
		self.ended = hit_eof and (self.duration_ms > 0 and target_ms >= self.duration_ms)
		self.mission_outcome = ff_mission_outcome
		self.last_camera_pos = camera_pos
		self.current_hb_state = ff_hb_state
		self.is_seeking = false

		if ad.on_hb_state then
			ad.on_hb_state(ff_hb_state)
		end
		if ad.on_finish_seek then
			ad.on_finish_seek(target_ms, camera_pos, ff_mission_outcome)
		end
		return true
	end

	-- 进度条纯屏幕几何定位（不依赖 HUD 面板对象，按屏幕尺寸塞进原版玩家状态栏下方空隙）
	-- 原版玩家面板底边在设计坐标 y=54（外框底 y=53，【源码】lua__settings__hud_settings_default.lua:8 / lua__hud__hud.lua:877）；
	-- 进度条外框占设计坐标 y=5..47，与 rows/small 底部面板和 sides 左右列均留足清晰空隙。
	local function compute_bar_layout(sw, sh)
		sw = (raw_type(sw) == "number" and sw > 0) and sw or CFG.BAR_DESIGN_W
		sh = (raw_type(sh) == "number" and sh > 0) and sh or CFG.BAR_DESIGN_H
		local bs = mmin(sw / CFG.BAR_DESIGN_W, sh / CFG.BAR_DESIGN_H)
		if bs <= 0 then bs = 1 end
		local bar_w = floor(sw * CFG.BAR_WIDTH_RATIO)
		local bar_h = mmax(36, floor(CFG.BAR_HEIGHT_DESIGN * bs + 0.5))
		local bar_x = floor((sw - bar_w) * 0.5)
		local bar_y = mmax(4, floor(CFG.BAR_BOTTOM_MARGIN_DESIGN * bs + 0.5))
		local slim_w = bar_w
		local slim_x = bar_x
		local slim_y = mmax(4, floor(CFG.BAR_SLIM_Y_DESIGN * bs + 0.5))
		local slim_h = CFG.BAR_SLIM_HEIGHT_PX
		return {
			bs = bs,
			bar_x = bar_x,
			bar_y = bar_y,
			bar_w = bar_w,
			bar_h = bar_h,
			outer_x1 = bar_x - 2,
			outer_y1 = bar_y - 1,
			outer_x2 = bar_x + bar_w + 2,
			outer_y2 = bar_y + bar_h + 1,
			slim_x = slim_x,
			slim_y = slim_y,
			slim_w = slim_w,
			slim_h = slim_h,
		}
	end

	-- 计算通用屏幕提示（Toast）底边像素坐标（水平居中，1080p 与多分辨率 × 3 种 8 人摆法零重叠）：
	--   - HUD 隐藏时：画在展开态进度条外框顶边再往上 TOAST_GAP_DESIGN * bs
	--   - HUD 显示且 <=4 人：放到 1~4 号底排面板外框顶边（54+76+1=131）再往上 TOAST_GAP_DESIGN * bs（设计 y=145）
	--   - HUD 显示且 5~8 人：放到 8 人 rows 二排面板外框顶边（181+76+1=258）再往上 TOAST_GAP_DESIGN * bs（设计 y=272），
	--     低于中央大图标外框底边（360-38-1=321），与 rows / small / sides 三种摆法均零重叠
	local function compute_toast_y(sw, sh, lay, hud_hidden, has_8p_slots)
		sw = (raw_type(sw) == "number" and sw > 0) and sw or CFG.BAR_DESIGN_W
		sh = (raw_type(sh) == "number" and sh > 0) and sh or CFG.BAR_DESIGN_H
		lay = lay or compute_bar_layout(sw, sh)
		local bs = lay.bs
		local base_y = lay.outer_y2 + floor(CFG.TOAST_GAP_DESIGN * bs + 0.5)
		if hud_hidden then
			return base_y
		end
		local off_y = (sh - CFG.BAR_DESIGN_H * bs) * 0.5
		local panel_top_design = has_8p_slots
			and (CFG.HUD_PANEL_ROW2_Y_DESIGN + CFG.HUD_PANEL_NORMAL_H + CFG.HUD_PANEL_BORDER_Y)
			or (CFG.HUD_MARGIN_Y + CFG.HUD_PANEL_NORMAL_H + CFG.HUD_PANEL_BORDER_Y)
		local safe_y = floor(off_y + (panel_top_design + CFG.TOAST_GAP_DESIGN) * bs + 0.5)
		return mmax(base_y, safe_y)
	end

	-- 进度条展开 / 收起状态判定（纯逻辑，供运行期 BarUI 与离线校验共用）：
	--   - 鼠标移动超过阈值 -> 立即展开并刷新计时；停住超过 BAR_HIDE_DELAY（2s）自动收回细黄条并隐藏光标
	--   - 正在拖动或鼠标悬停在已展开的进度条上 -> 不自动收起
	local function eval_bar_visibility(ui, now, mx, my, has_mouse, lay, left_just_pressed)
		local moved = false
		if has_mouse then
			if ui.has_mouse then
				if abs(mx - ui.mx) > CFG.BAR_MOUSE_MOVE_PX or abs(my - ui.my) > CFG.BAR_MOUSE_MOVE_PX then
					ui.last_mouse_move = now
					moved = true
				end
			else
				ui.has_mouse = true
			end
			ui.mx = mx
			ui.my = my
		end
		local hover_bar = has_mouse
			and mx >= lay.bar_x and mx <= (lay.bar_x + lay.bar_w)
			and my >= lay.bar_y and my <= (lay.bar_y + lay.bar_h)
		if left_just_pressed and hover_bar and ui.bar_visible then
			ui.last_mouse_move = now
		end
		local keep_hover = ui.bar_visible and hover_bar
		local want_visible = ui.dragging
			or keep_hover
			or ((now - ui.last_mouse_move) < CFG.BAR_HIDE_DELAY)
		ui.bar_visible = want_visible
		return want_visible, hover_bar, moved
	end

	-- 解析文件头 ext 中的 hb_bl_perks（格式：slot:peer=perk;...）并同时按 slot 与映射后 peer 建索引
	function CoreUtil.parse_replay_perks(raw_str, map_peer_fn)
		local by_slot, by_peer = {}, {}
		if raw_type(raw_str) ~= "string" or raw_str == "" then
			return { by_slot = by_slot, by_peer = by_peer }
		end
		for seg in raw_str:gmatch("[^;]+") do
			local sp, pk = seg:match("^([^=]+)=(.+)$")
			if sp and pk and pk ~= "" then
				local slot_s, peer_s = sp:match("^(%d*):(.*)$")
				local slot_n = tonumber(slot_s)
				if slot_n and slot_n > 0 then
					by_slot[slot_n] = pk
				end
				if peer_s and peer_s ~= "" then
					by_peer[peer_s] = pk
					if raw_type(map_peer_fn) == "function" then
						local mp = map_peer_fn(peer_s)
						if raw_type(mp) == "string" and mp ~= "" then
							by_peer[mp] = pk
						end
					end
				end
			end
		end
		return { by_slot = by_slot, by_peer = by_peer }
	end

	-- 构建回放期左侧统一状态栏行（摘要徽章 + 录制的 200+ 修正参数实时 HUD 状态行）
	function CoreUtil.build_replay_hud_lines(replay_state, is_zh)
		if raw_type(replay_state) ~= "table" or replay_state.active ~= true or replay_state.hud_hidden == true then
			return nil
		end
		local col_fn = rawget(_G, "Color")
		local function mk_col(a, r, g, b)
			if raw_type(col_fn) == "function" then
				return col_fn(a, r, g, b)
			end
			return { a, r, g, b }
		end
		local lines = {}
		local rc = replay_state.replay_cmod
		local bal = replay_state.replay_bal == true
		local hs = replay_state.hb_state
		if not bal and raw_type(hs) == "table" and hs.bal_on == true then
			bal = true
		end
		local cmod_n = raw_type(rc) == "table" and (tonumber(rc.active_count) or 0) or 0
		local cards = raw_type(rc) == "table" and raw_type(rc.cards_str) == "string" and rc.cards_str or ""
		if bal or cmod_n > 0 or cards ~= "" then
			local segs = {}
			if bal then
				segs[#segs + 1] = is_zh and "更好的战备平衡" or "Better Gear Balance"
			end
			if cmod_n > 0 then
				segs[#segs + 1] = is_zh and sformat("修正参数(%d项)", cmod_n) or sformat("Modifiers(%d)", cmod_n)
			end
			if cards ~= "" then
				local short_c = CoreUtil.utf8_truncate(cards, 36)
				segs[#segs + 1] = short_c
			end
			local prefix = is_zh and "[回放状态] " or "[REPLAY] "
			lines[#lines + 1] = { prefix .. tconcat(segs, " · "), mk_col(255, 255, 220, 110) }
		end
		if raw_type(hs) == "table" and raw_type(hs.hud) == "table" then
			for i = 1, #hs.hud do
				local h = hs.hud[i]
				if raw_type(h) == "table" and raw_type(h.text) == "string" and h.text ~= "" then
					lines[#lines + 1] = { h.text, mk_col(h.a or 255, h.r or 240, h.g or 220, h.b or 140) }
				end
			end
		end
		return #lines > 0 and lines or nil
	end

	-- 导出纯 Lua 核心层供离线校验脚本 tools/netplay_check.lua 直接调用
	local Core = {
		CFG = CFG,
		REC = REC,
		VTYPE = VTYPE,
		TMODE = TMODE,
		RPC_CLASS = RPC_CLASS,
		CLIENT_DIR0_TO_ALLOW = CLIENT_DIR0_TO_ALLOW,
		CLIENT_MASTER_ONLY_RPCS = CLIENT_MASTER_ONLY_RPCS,
		classify_rpc = classify_rpc,
		sanitize_roster = sanitize_roster,
		build_peer_mapper = build_peer_mapper,
		clone_shadow = clone_shadow,
		shadow_equal = shadow_equal,
		decode_f32le = decode_f32le,
		decode_f64le = decode_f64le,
		compute_bar_layout = compute_bar_layout,
		compute_toast_y = compute_toast_y,
		eval_bar_visibility = eval_bar_visibility,
		CoreUtil = CoreUtil,
		parse_replay_perks = CoreUtil.parse_replay_perks,
		build_replay_hud_lines = CoreUtil.build_replay_hud_lines,
		should_accept_client_rpc = CoreUtil.should_accept_client_rpc,
		chat_upto = CoreUtil.chat_upto,
		utf8_truncate = CoreUtil.utf8_truncate,
		required_player_slots = CoreUtil.required_player_slots,
		check_slot_capacity = CoreUtil.check_slot_capacity,
		dedup_mission_start_players = CoreUtil.dedup_mission_start_players,
		mission_start_card_pos = CoreUtil.mission_start_card_pos,
		collect_cam_slots = CoreUtil.collect_cam_slots,
		next_cam_slot = CoreUtil.next_cam_slot,
		step_cam_slot = CoreUtil.step_cam_slot,
		default_cam_slot = CoreUtil.default_cam_slot,
		format_cam_label = CoreUtil.format_cam_label,
		is_peer_mode_wire = CoreUtil.is_peer_mode_wire,
		compute_shared_cam_plan = CoreUtil.compute_shared_cam_plan,
		compute_hud_panel_rects = CoreUtil.compute_hud_panel_rects,
		NrecStream = NrecStream,
		NrecFile = NrecFile,
		IntensityScanner = IntensityScanner,
		VirtualGameSession = VirtualGameSession,
		ReplayPlayer = ReplayPlayer,
	}
	rawset(_G, "HellBoxNetPlayCore", Core)

	-- 若当前在离线 LuaJIT 环境下（无 Bitsquid 引擎全局），到此结束，不安装游戏钩子
	if raw_type(rawget(_G, "WorldManager")) ~= "table" or raw_type(rawget(_G, "Boot")) ~= "table" then
		return
	end

	-- =========================================================================
	-- 第二部分：HD1 游戏运行时适配层
	-- =========================================================================
	local R = {
		active = false, -- 是否处于完整回放周期（StateMissionStart ~ StateGame）
		lobby_fake = false, -- 假大厅开关（在 StateGame.on_exit 完成后关闭）
		in_game = false, -- 是否已进入 StateGame
		exiting = false, -- 是否正在退出回放返回飞船
		player = nil, -- ReplayPlayer 实例
		nrec = nil, -- 当前打开的 NrecFile
		vsession = nil, -- 当前 VirtualGameSession
		state_game = nil, -- 当前 StateGame 实例
		router = nil, -- 当前 NetworkRouter
		spawner = nil, -- 当前 EntitySpawner
		last_trigger_poll = 0,
		last_cmd_poll = 0,
		consumed_trigger_path = nil, -- 防止退出回放回到飞船后立刻循环重播
		has_faded_in = false,
		snapped_first_char = false,
		fade_in_timer = 0,
		real_dt = 0,
		post_seek_nudge_frames = 0,
		post_seek_dead_nudge = 0, -- 暂停态 Seek 同步已死实体后的短步进帧数
		suppress_death_fx = false, -- Seek 及后置步进期间屏蔽 on_dead/on_bleed_dead 惨叫与血花
		suppress_obj_banner_frames = 0, -- Seek 落地帧静默 MissionManager 完成横幅，防延迟字段同步误弹
		initial_pump_done = false,
		cam_mode = 0, -- 0 = 公共视角（原游戏同屏/分屏兼容），1..13 = 跟随指定玩家槽位
		cam_label = "ALL",
		default_cam_slot = 1, -- 本局默认槽位（录像拥有者 / 1号位，供切回跟随与全员分屏分散时锚定）
		cam_last_follow_slot = 1, -- 上次跟随的玩家槽位（公共↔跟随一键切换时恢复）
		cam_follow_av = nil, -- 当前正在跟的单位（人物或所乘载具），用于检测首次出现/复活/换新身体
		cam_snap_pending = false, -- 为真时下一帧通过 interp=1/dt 直接到位到原版跟随取景
		shared_cam_dist = nil, -- 公共视角动态拉远平滑缓存（米）
		shared_cam_submode = nil, -- 公共视角当前子模式（vanilla / split_group / split_anchor / empty）
		scanner = nil, -- IntensityScanner 实例（分帧扫描波形与关键时刻）
		scanner_applied = false,
		-- 关卡实体"藏不删"与单向变化/残骸恢复表
		level_orig_info = {}, -- [identifier] = { unit, pos={x,y,z}, rot={x,y,z,w}, level, unit_path, obj_name_key }
		level_unit_to_id = {}, -- [unit] = identifier（包含原单位与克隆替身）
		hidden_level_ids = {}, -- [identifier] = true
		wrecked_level_ids = {}, -- [identifier] = true（受 on_dead/set_dead 破坏）
		dirty_level_ids = {}, -- [identifier] = true（任意单向变化：升级/发射/激活/残骸等）
		unit_level_override = {}, -- [cloned_unit] = orig_level
		level_obj_meta = {}, -- [identifier] = { level_gid, ignore, name_single, name_plural }（供 IntensityScanner 按原版 Unit.level 分组）
		objective_names = {}, -- [identifier] = { single = key, plural = key }
		has_8p_slots = false, -- 当前录像是否含 5~8 号槽位（供 Toast 避让 8 人两排面板）
		light_on = false, -- 开灯状态（L 键 / 进度条按钮切换，仅改视口配色）
		hud_hidden = false, -- Tab 隐藏/显示原版 HUD 与底部细黄条
		hud_was_hidden_by_us = false, -- 标记上帧由回放隐藏了 HUD，切回时调一次 Hud:show()
		hud_panel_rects = {}, -- [slot] = { slot, x, y, w, h } 当帧各玩家状态栏屏幕像素矩形（供回放点击切换视角）
		cur_hud_slot = nil, -- draw_hud 期间临时记录当前绘制的玩家槽位号
		replay_cmod = nil, -- 录像头解析的 200+ 修正参数只读配置（绝不污染本机 CustomModifiersMod.mods）
		replay_bal = false, -- 本局录像是否开启「更好的战备平衡」
		replay_split = false, -- 本局录像是否开启「出击槽位拆分」
		replay_perks = nil, -- 本局录像各玩家真实天赋映射 { by_slot = {}, by_peer = {} }
		hb_state = nil, -- 当前回放时刻的 REC.HB_STATE 实时状态快照（better_perks 状态 + 200+ HUD 行 + 视觉态）
		logged_light_err = false, -- 开灯/恢复失败只记一次日志
		chat_open = false, -- 回车/聊天键打开的消息记录框状态
		logged_chat_seek_err = false, -- Seek 重建聊天记录失败只记一次日志
		-- 进度条 UI 与鼠标状态
		ui = {
			mx = -1,
			my = -1,
			has_mouse = false,
			prev_left_down = false,
			last_mouse_move = 0,
			esc_confirm_until = 0,
			toast_text = nil,
			toast_until = 0,
			play_icon_lit = false,
			play_icon_alpha = 0,
			play_icon_last_t = 0,
			prev_ended = false,
			bar_visible = false,
			cursor_shown = false,
			dragging = false,
			drag_ms = 0,
			last_live_scrub = 0,
			lang_checked = false,
			glyph_checked = false,
			is_chinese = false,
			mul_glyph = "x",
		},
		-- 按键缓存
		keys = nil,
		-- Schema 缓存
		schema_loaded = false,
		fields_arrays = {},
		field_types = {},
		-- 延迟挂钩完成标记
		hooked = {},
		-- 静音/排空用空 receiver
		dummy_receiver = setmetatable({}, {
			__index = function()
				return function() end
			end,
		}),
	}
	rawset(_G, "HellBoxNetPlayState", R)

	-- 日志助手（走 HellBox 统一日志通道）
	local function log_msg(msg, level)
		local fn = rawget(_G, "HellBoxLog")
		if raw_type(fn) == "function" then
			pcall(fn, "netplay", tostring(msg), level or "INFO")
		end
	end

	local function hellbox_dir()
		local appdata = os.getenv("APPDATA")
		if not appdata or appdata == "" then
			return nil
		end
		return sgsub(appdata, "\\", "/") .. "/Arrowhead/Helldivers/hellbox/"
	end

	local function trim_line(s)
		if not s then return "" end
		s = sgsub(s, "^%s+", "")
		s = sgsub(s, "%s+$", "")
		-- 兼容用户把路径用双引号包起来的情况
		if #s >= 2 and ssub(s, 1, 1) == '"' and ssub(s, -1) == '"' then
			s = ssub(s, 2, -2)
		end
		return s
	end

	local function read_trigger_file()
		local dir = hellbox_dir()
		if not dir then return nil end
		local f = io.open(dir .. "netplay.txt", "rb")
		if not f then return nil end
		local content = f:read("*a")
		f:close()
		if not content then return nil end
		for line in string.gmatch(content, "[^\r\n]+") do
			local cleaned = trim_line(line)
			if cleaned ~= "" and ssub(cleaned, 1, 1) ~= "#" then
				return cleaned
			end
		end
		return nil
	end

	-- 需求 4：确认启动回放时立即删除 netplay.txt，删不掉则改名为 netplay-done.txt
	local function consume_trigger_file()
		local dir = hellbox_dir()
		if not dir then return end
		local src = dir .. "netplay.txt"
		local ok_rm, r1, r2 = pcall(os.remove, src)
		if ok_rm and r1 then
			log_msg("已删除用完的触发文件: netplay.txt", "INFO")
			return
		end
		local dst = dir .. "netplay-done.txt"
		pcall(os.remove, dst)
		local ok_rn, n1, n2 = pcall(os.rename, src, dst)
		if ok_rn and n1 then
			log_msg("删除 netplay.txt 失败(" .. tostring(r2 or r1) .. ")，已改名为 netplay-done.txt", "WARN")
		else
			log_msg("清理触发文件 netplay.txt 失败: rm=" .. tostring(r2 or r1) .. " rn=" .. tostring(n2 or n1), "WARN")
		end
	end

	-- 影值实例化为 Bitsquid 引擎新鲜 userdata（绝不缓存跨帧）
	local function materialize_engine_value(v)
		if raw_type(v) ~= "table" then
			return v
		end
		local nt = v._nt
		if nt == "v3" then
			return Vector3(v.x or 0, v.y or 0, v.z or 0)
		elseif nt == "q" then
			return Quaternion.from_elements(v.x or 0, v.y or 0, v.z or 0, v.w or 1)
		elseif nt == "v2" then
			return Vector2(v.x or 0, v.y or 0)
		end
		local out = {}
		for i = 1, #v do
			out[i] = materialize_engine_value(v[i])
		end
		return out
	end

	-- 缺失字段安全默认值（防止 ComponentManager / read_fields 对 nil 解包崩溃）
	local function default_engine_value_for_type(ftype)
		if ftype == "position" or ftype == "vector3" or ftype == "direction" then
			return Vector3.zero()
		elseif ftype == "rotation" then
			return Quaternion.identity()
		elseif ftype == "unit" or ftype == "game_object_id" then
			return CFG.INVALID_GO_ID
		elseif ftype == "bool" then
			return false
		elseif ftype == "string" then
			return ""
		elseif ftype == "unit_array_4" or ftype == "goid_array_4" then
			return { CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID }
		elseif ftype == "unit_array_8" or ftype == "goid_array_8" then
			return {
				CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID,
				CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID,
			}
		elseif ftype == "unit_array_healbeam" then
			return { CFG.INVALID_GO_ID, CFG.INVALID_GO_ID, CFG.INVALID_GO_ID }
		elseif ftype == "color" then
			return { 255, 255, 255, 255 }
		elseif ftype == "char_array" or ftype == "extended_char_array" or ftype == "map_position" or ftype == "animation_state" then
			return {}
		end
		return 0
	end

	-- 加载游戏原生 game_object_fields_lookup 与 game_object_types
	local function ensure_schema_loaded()
		if R.schema_loaded then return end
		R.schema_loaded = true
		-- 2026-11-27 更正：这两个资源游戏里有（ComponentManager.init 自己就 require 字段表），
		-- 只是不在我们反编译的脚本里。fields_arrays 是每帧位置 / 状态更新的唯一来源，不能关。
		local ok1, lookup = pcall(require, "lua/generated/game_object_fields_lookup")
		if ok1 and raw_type(lookup) == "table" then
			for go_type, fmap in pairs(lookup) do
				if raw_type(fmap) == "table" then
					local arr = {}
					for fname, bidx in pairs(fmap) do
						if raw_type(bidx) == "number" then
							arr[bidx] = fname
						end
					end
					R.fields_arrays[go_type] = arr
				end
			end
		end
		local ok2, types_tbl = pcall(require, "lua/generated/game_object_types")
		if ok2 and raw_type(types_tbl) == "table" then
			for go_type, def in pairs(types_tbl) do
				if raw_type(def) == "table" then
					local ft = {}
					for fname, fspec in pairs(def) do
						if raw_type(fspec) == "string" then
							ft[fname] = fspec
						elseif raw_type(fspec) == "table" and raw_type(fspec.type) == "string" then
							ft[fname] = fspec.type
						end
					end
					R.field_types[go_type] = ft
				end
			end
		end
		local n1, n2 = 0, 0
		for _ in pairs(R.fields_arrays) do n1 = n1 + 1 end
		for _ in pairs(R.field_types) do n2 = n2 + 1 end
		log_msg("字段表加载: fields_lookup=" .. tostring(ok1) .. " 类型数=" .. n1 .. " | game_object_types=" .. tostring(ok2) .. " 类型数=" .. n2, (n1 > 0) and "INFO" or "ERROR")
	end

	-- -------------------------------------------------------------------------
	-- 关卡实体"藏不删"、单向变化原地换新（LevelRec）与静默尸体同步（DeadSync）
	-- 收敛至表内，减少外层 local 数量
	-- -------------------------------------------------------------------------
	local LevelRec = {}
	local DeadSync = {}

	local function capture_level_units(spawner)
		R.level_orig_info = {}
		R.level_unit_to_id = {}
		R.hidden_level_ids = {}
		R.wrecked_level_ids = {}
		R.dirty_level_ids = {}
		R.unit_level_override = {}
		R.level_obj_meta = {}
		R.objective_names = {}
		if not spawner or raw_type(spawner.level_id_to_unit) ~= "table" then
			return
		end
		local lsm = rawget(_G, "LuaSettingsManager")
		local level_to_gid = {}
		local next_lvl_gid = 0
		local cnt = 0
		for lid, unit in pairs(spawner.level_id_to_unit) do
			if unit and Unit.alive(unit) then
				local ok_p, px, py, pz = pcall(function()
					return Vector3.to_elements(Unit.world_position(unit, 0))
				end)
				local ok_r, rx, ry, rz, rw = pcall(function()
					return Quaternion.to_elements(Unit.world_rotation(unit, 0))
				end)
				local ok_l, lvl = pcall(Unit.level, unit)
				local ok_u, upath = pcall(function()
					if Unit.has_data(unit, "unit_path") then
						return Unit.get_data(unit, "unit_path")
					end
					return nil
				end)
				local name_single, name_plural, ignore_obj = nil, nil, false
				if lsm and lsm.get_settings_by_unit then
					local ok_s, stg = pcall(lsm.get_settings_by_unit, lsm, unit)
					if ok_s and raw_type(stg) == "table" and raw_type(stg.objective_info) == "table" then
						local oi = stg.objective_info
						name_single = oi.display_name_single
						name_plural = oi.display_name_plural
						ignore_obj = (oi.ignore_objective_logic == true)
					end
				end
				local lvl_gid = nil
				if ok_l and lvl ~= nil then
					lvl_gid = level_to_gid[lvl]
					if not lvl_gid then
						next_lvl_gid = next_lvl_gid + 1
						lvl_gid = next_lvl_gid
						level_to_gid[lvl] = lvl_gid
					end
				end
				local obj_name_key = name_single or name_plural
				R.level_orig_info[lid] = {
					unit = unit,
					pos = ok_p and { px, py, pz } or nil,
					rot = ok_r and { rx, ry, rz, rw } or nil,
					level = ok_l and lvl or nil,
					unit_path = ok_u and upath or nil,
					obj_name_key = obj_name_key,
				}
				R.level_obj_meta[lid] = {
					level_gid = lvl_gid,
					ignore = ignore_obj,
					name_single = name_single,
					name_plural = name_plural,
				}
				if name_single or name_plural then
					R.objective_names[lid] = { single = name_single, plural = name_plural }
				end
				R.level_unit_to_id[unit] = lid
				cnt = cnt + 1
			end
		end
		log_msg("已登记关卡实体用于藏不删与单向恢复保护: " .. tostring(cnt), "INFO")
	end

	-- 回放藏单位时关物理的统一入口（2026-11-28 查清的闪退原因，崩溃转储 helldivers.exe+0x2c9844）：
	-- 引擎 Unit.disable_physics 拆掉全部碰撞体并把单位记的碰撞体数量清 0【反汇编 helldivers.exe 0x72e90】；
	-- 之后若原版组件再 Unit.create_actor（钻地敌人 ActorSpawnerComponent.update_slaves、弹药 / 武器拾取、炮塔等十几个组件都会），
	-- 新碰撞体写进槽位却不计数【反汇编 0x71560】，单位删掉时漏删，物理每帧按骨骼更新它时读到已释放的骨骼矩阵 → 闪退。
	-- 所以：关物理时在单位上记标记，回放期间对带标记的单位跳过 create_actor；开回物理时清标记。回放结束换回原函数。
	local PHYS_OFF_KEY = "hb_replay_phys_off"

	local function guard_create_actor()
		if R.orig_create_actor or raw_type(Unit) ~= "table" or raw_type(Unit.create_actor) ~= "function" then
			return
		end
		local orig = Unit.create_actor
		R.orig_create_actor = orig
		-- 2026-12-16：使用变参 ... 透传实参个数，禁止固定多形参向 Stingray C++ API 补出尾随 nil
		Unit.create_actor = function(unit, ...)
			if R.active and unit and Unit.alive(unit) then
				local ok, off = pcall(Unit.get_data, unit, PHYS_OFF_KEY)
				if ok and off then
					R.create_actor_skips = (R.create_actor_skips or 0) + 1
					return nil
				end
			end
			return orig(unit, ...)
		end
	end

	local function unguard_create_actor()
		if R.orig_create_actor then
			if R.create_actor_skips and R.create_actor_skips > 0 then
				log_msg("回放期间挡下关了物理的单位上的 create_actor: " .. tostring(R.create_actor_skips) .. " 次", "INFO")
			end
			Unit.create_actor = R.orig_create_actor
			R.orig_create_actor = nil
			R.create_actor_skips = 0
		end
	end

	local function replay_physics_off(unit)
		guard_create_actor()
		pcall(Unit.set_data, unit, PHYS_OFF_KEY, true)
		if Unit.disable_physics then
			pcall(Unit.disable_physics, unit)
		end
	end

	local function replay_physics_on(unit)
		pcall(Unit.set_data, unit, PHYS_OFF_KEY, false)
		if Unit.enable_physics then
			pcall(Unit.enable_physics, unit)
		end
	end

	local function hide_level_unit_by_id(lid)
		local info = R.level_orig_info[lid]
		local unit = (R.spawner and R.spawner.level_id_to_unit and R.spawner.level_id_to_unit[lid]) or (info and info.unit)
		if not unit or not Unit.alive(unit) then
			return
		end
		R.hidden_level_ids[lid] = true
		pcall(Unit.set_unit_visibility, unit, false)
		replay_physics_off(unit)
		if info and info.pos then
			pcall(Unit.set_local_position, unit, 0, Vector3(info.pos[1], info.pos[2], CFG.HIDE_Z))
		end
	end

	local function restore_level_unit_by_id(lid)
		if not R.hidden_level_ids[lid] then
			return
		end
		R.hidden_level_ids[lid] = nil
		local info = R.level_orig_info[lid]
		local unit = (R.spawner and R.spawner.level_id_to_unit and R.spawner.level_id_to_unit[lid]) or (info and info.unit)
		if not unit or not Unit.alive(unit) then
			return
		end
		if info and info.pos then
			pcall(Unit.set_local_position, unit, 0, Vector3(info.pos[1], info.pos[2], info.pos[3]))
		end
		if info and info.rot then
			pcall(Unit.set_local_rotation, unit, 0, Quaternion.from_elements(info.rot[1], info.rot[2], info.rot[3], info.rot[4]))
		end
		replay_physics_on(unit)
		pcall(Unit.set_unit_visibility, unit, true)
	end

	-- 清理各任务组件 objective_data[lvl].position 里即将被换新旧 unit 的位置槽位，防反复回拖叠加重复图标
	-- 【源码】lua__components__objective_interact_object_component.lua:235-240, 279-285
	LevelRec.OBJ_COMP_NAMES = {
		"objective_interact_object",
		"objective_destroy_object",
		"objective_defend_object",
		"objective_hold_object",
		"objective_carry_object",
		"objective_assassinate",
		"objective_escort",
		"objective_convoy",
		"objective_sweep_and_find",
		"objective_boss",
	}

	function LevelRec.rebuild_objective_positions_for_level(comp, lvl)
		if not comp or not lvl or raw_type(comp.objective_data) ~= "table" then return end
		local od = comp.objective_data[lvl]
		if raw_type(od) ~= "table" then return end
		local em = comp.entity_manager
		if not em or not em.get_slave_entities then return end
		local ok, slaves = pcall(em.get_slave_entities, em, comp.name)
		if not ok or raw_type(slaves) ~= "table" then return end
		local new_pos = {}
		local idx = 0
		for u, ext in pairs(slaves) do
			if u and Unit.alive(u) and Unit.level(u) == lvl and raw_type(ext) == "table" and raw_type(ext.state) == "table" then
				idx = idx + 1
				ext.state.position_index = idx
				local ok_p, px, py, pz = pcall(function()
					return Vector3.to_elements(Unit.world_position(u, 0))
				end)
				local box = { x = ok_p and px or 0, y = ok_p and py or 0, z = ok_p and pz or 0 }
				if ext.state.mission_state then
					box.state = ext.state.mission_state
				end
				new_pos[idx] = box
			end
		end
		od.position = new_pos
	end

	-- 原地克隆恢复发生单向变化/变残骸的关卡实体（仅使用原单位自带的 unit_path，绝不编造路径）
	function LevelRec.recover_level_unit(lid)
		if not R.dirty_level_ids[lid] and not R.wrecked_level_ids[lid] then
			return
		end
		local info = R.level_orig_info[lid]
		local spawner = R.spawner
		if not info or not spawner then
			R.dirty_level_ids[lid] = nil
			R.wrecked_level_ids[lid] = nil
			return
		end
		if CFG.WRECK_RECOVERY_MODE ~= "clone" then
			R.dirty_level_ids[lid] = nil
			R.wrecked_level_ids[lid] = nil
			return
		end
		local upath = info.unit_path
		if raw_type(upath) ~= "string" or upath == "" or not info.pos or not info.rot then
			log_msg("关卡物件无法原地换新（无有效 unit_path），降级保留 HUD 状态: id=" .. tostring(lid), "WARN")
			R.dirty_level_ids[lid] = nil
			R.wrecked_level_ids[lid] = nil
			return
		end
		local world = spawner.world_proxy and spawner.world_proxy:get_world()
		if not world then return end

		-- 安全核验：允许关卡原单位路径位于 network_object_lookup 或 unit_paths 中（【源码】entity_spawner.lua:31, 495-541）
		local known_valid = false
		if raw_type(spawner.network_object_lookup) == "table" and spawner.network_object_lookup[upath] ~= nil then
			known_valid = true
		end
		if not known_valid and raw_type(spawner.unit_paths) == "table" then
			for _, p in pairs(spawner.unit_paths) do
				if p == upath then
					known_valid = true
					break
				end
			end
		end
		if not known_valid then
			log_msg("关卡物件 unit_path 不在已注册网络对象表中，降级保留 HUD 状态: id=" .. tostring(lid) .. " path=" .. tostring(upath), "WARN")
			R.dirty_level_ids[lid] = nil
			R.wrecked_level_ids[lid] = nil
			return
		end

		local old_unit = spawner.level_id_to_unit[lid]
		local ok_sp, clone = pcall(
			World.spawn_unit,
			world,
			upath,
			Vector3(info.pos[1], info.pos[2], info.pos[3]),
			Quaternion.from_elements(info.rot[1], info.rot[2], info.rot[3], info.rot[4])
		)
		if ok_sp and clone and Unit.alive(clone) then
			if old_unit and Unit.alive(old_unit) then
				pcall(Unit.set_unit_visibility, old_unit, false)
				replay_physics_off(old_unit)
				pcall(Unit.set_local_position, old_unit, 0, Vector3(info.pos[1], info.pos[2], CFG.HIDE_Z))
			end
			spawner.level_id_to_unit[lid] = clone
			if raw_type(spawner.level_unit_to_id) == "table" then
				spawner.level_unit_to_id[clone] = lid
			end
			if raw_type(spawner.unit_to_level_id) == "table" then
				spawner.unit_to_level_id[clone] = lid
			end
			R.level_unit_to_id[clone] = lid
			if info.level then
				R.unit_level_override[clone] = info.level
			end
			R.dirty_level_ids[lid] = nil
			R.wrecked_level_ids[lid] = nil
			R.hidden_level_ids[lid] = nil
			log_msg("关卡物件原地换新成功: id=" .. tostring(lid) .. " path=" .. tostring(upath), "INFO")
		else
			log_msg("关卡物件原地换新失败，降级保留 HUD 状态: id=" .. tostring(lid) .. " err=" .. tostring(clone), "WARN")
			R.dirty_level_ids[lid] = nil
			R.wrecked_level_ids[lid] = nil
		end
	end

	-- Seek 后同步所有任务物件组件状态、清理残留撤离穿梭机，并回退右上角任务列表（MissionManager.objectives）
	-- 【源码】lua__components__objective_interact_object_component.lua:287-340 / lua__managers__mission_manager.lua:304-325
	function LevelRec.sync_objectives_after_seek(target_objs, mstate_map)
		local sg = R.state_game
		if not sg or not sg.entity_manager then return end
		local em = sg.entity_manager
		local es = sg.entity_storage
		local world = R.spawner and R.spawner.world_proxy and R.spawner.world_proxy:get_world()

		-- 1) 清理撤离点（objective_extract_lz）残留穿梭机
		-- 【源码】lua__components__objective_extract_lz_component.lua:359-406
		if em.get_slave_entities then
			local ok_lz, lz_slaves = pcall(em.get_slave_entities, em, "objective_extract_lz")
			if ok_lz and raw_type(lz_slaves) == "table" then
				for unit, ext in pairs(lz_slaves) do
					local st = raw_type(ext) == "table" and ext.state
					if st and Unit.alive(unit) then
						local gid = es and es.go_id and es:go_id(unit)
						local tobj = gid and target_objs[gid]
						local target_ss = tobj and tobj.fields and tobj.fields.shuttle_state or 0
						if target_ss < 4 and st.shuttle and Unit.alive(st.shuttle) and world then
							pcall(World.destroy_unit, world, st.shuttle)
							st.shuttle = nil
							st.shuttle_state_old = target_ss
							log_msg("Seek 回退清理残留撤离穿梭机 go_id=" .. tostring(gid), "INFO")
						end
					end
				end
			end
		end

		-- 2) 对复用任务物件复位过期的 forced_mission_state，并紧凑重建位置与重算 objective_data
		local comps = em.components
		if raw_type(comps) == "table" then
			for i = 1, #LevelRec.OBJ_COMP_NAMES do
				local cname = LevelRec.OBJ_COMP_NAMES[i]
				local comp = comps[cname]
				if raw_type(comp) == "table" then
					local ok_sl, slaves = pcall(em.get_slave_entities, em, cname)
					if ok_sl and raw_type(slaves) == "table" then
						local touched_levels = {}
						for unit, ext in pairs(slaves) do
							if unit and Unit.alive(unit) and raw_type(ext) == "table" and raw_type(ext.state) == "table" then
								local st = ext.state
								local gid = es and es.go_id and es:go_id(unit)
								local tobj = gid and target_objs[gid]
								local target_ms = tobj and tobj.fields and tobj.fields.mission_state
								local forced_ms = gid and mstate_map and mstate_map[gid]
								if (target_ms == nil or target_ms == 0) and (forced_ms == nil or forced_ms == 0) then
									st.forced_mission_state = nil
									st.mission_state = "pending"
								elseif forced_ms == 1 or target_ms == 1 then
									if forced_ms == 1 then st.forced_mission_state = "complete" end
									st.mission_state = "complete"
								elseif forced_ms == 2 or target_ms == 2 then
									if forced_ms == 2 then st.forced_mission_state = "failed" end
									st.mission_state = "failed"
								end
								if cname == "objective_defend_object" and tobj and tobj.fields and tobj.fields.activated == false then
									st.previous_activated = false
								end
								local ok_lv, lvl = pcall(Unit.level, unit)
								if ok_lv and lvl then
									touched_levels[lvl] = true
								end
							end
						end
						-- 拖回到关卡实体尚未创建的开局空窗时，把未命中的 objective_data 一并回退为 pending
						if raw_type(comp.objective_data) == "table" then
							for lvl, od in pairs(comp.objective_data) do
								if not touched_levels[lvl] and raw_type(od) == "table" then
									od.state = "pending"
									if raw_type(od.params) == "table" then
										od.params[1] = 0
										od.params[2] = 0
									end
									od.position = {}
								end
							end
						end
						for lvl in pairs(touched_levels) do
							pcall(LevelRec.rebuild_objective_positions_for_level, comp, lvl)
						end
						if raw_type(comp.pre_update) == "function" then
							pcall(comp.pre_update, comp, 0)
						end
					end
				end
			end
		end

		-- 3) 同步右上角任务列表（MissionManager.objectives）：重置 last_state 防回拖弹横幅并亮出列表
		local mm = sg.mission_manager
		if mm and raw_type(mm.objectives) == "table" then
			for _, obj in ipairs(mm.objectives) do
				if raw_type(obj) == "table" then
					obj.last_state = obj.state
				end
			end
			if raw_type(mm.show_objectives_list) == "function" then
				pcall(mm.show_objectives_list, mm)
			end
		end
	end

	-- 需求 1：Seek 后对目标态已死的敌怪与潜兵静默切换为倒地尸体（无死亡惨叫与血花）
	-- 【源码】health_component.lua:313-351 / enemy_component.lua:1102-1116 / character_component.lua:698-730 / character_state_dead.lua:7
	function DeadSync.hide_unit_fallback(unit)
		pcall(Unit.set_unit_visibility, unit, false)
		-- 关物理前先告诉原版"碰撞体已拆过"：否则 EnemyComponent.update_slaves 之后会在关了物理的单位上
		-- 再 Unit.destroy_actor（2026-11-28 客机录像快进后物理引擎读空指针闪退，怀疑与此有关）
		if EntityAux and EntityAux.has_component then
			local ok_e, has_e = pcall(EntityAux.has_component, unit, "enemy")
			if ok_e and has_e then
				local est = EntityAux.state(unit, "enemy")
				if raw_type(est) == "table" then
					est.actors_destroyed = true
				end
			end
		end
		replay_physics_off(unit)
	end

	function DeadSync.sync_dead_units(dead_list)
		local sg = R.state_game
		local es = sg and sg.entity_storage
		if not es or raw_type(dead_list) ~= "table" or #dead_list == 0 then
			return
		end
		local world = R.spawner and R.spawner.world_proxy and R.spawner.world_proxy:get_world()
		local world_proxy = R.spawner and R.spawner.world_proxy or nil
		local dm = sg.decay_manager
		local corpse_cnt = 0
		local hide_cnt = 0

		-- 2026-12-10 防崩 / 2026-12-12 巨人防卡顿：触发 ragdoll_die / death 之前务必瞬移复位非 1.0x 体型缩放（如 Mini 潜兵 0.4x / 巨人 2.5x），
		-- 若刚从非 1.0x 缩回，则通过 _queue_deferred_ragdoll 延迟 2 帧待 1.0x 骨骼与 PhysX 步进稳定后再激活布娃娃。
		local function trigger_death_anim_safely(u, ev)
			local cm_s = rawget(_G, "CustomModifiersMod")
			if raw_type(cm_s) == "table" and raw_type(cm_s._reset_scale_for_ragdoll) == "function" then
				local ok_r, need_defer = pcall(cm_s._reset_scale_for_ragdoll, u, world_proxy)
				if ok_r and need_defer == true and raw_type(cm_s._queue_deferred_ragdoll) == "function" then
					cm_s._queue_deferred_ragdoll(u, ev, false)
					return
				end
				pcall(Unit.animation_event, u, ev)
				return
			end
			if u and Unit.alive(u) and Unit.local_scale and (Unit.teleport_local_scale or Unit.set_local_scale) then
				local ok_l, ls = pcall(Unit.local_scale, u, 0)
				if ok_l and ls and raw_type(ls.x) == "number" and math.abs(ls.x - 1.0) > 0.03 then
					if Unit.teleport_local_scale then
						pcall(Unit.teleport_local_scale, u, 0, Vector3(1, 1, 1))
					else
						pcall(Unit.set_local_scale, u, 0, Vector3(1, 1, 1))
					end
					if world and World and World.update_unit then
						pcall(World.update_unit, world, u)
					end
				end
			end
			pcall(Unit.animation_event, u, ev)
		end

		for i = 1, #dead_list do
			local item = dead_list[i]
			local unit = es:unit(item.go_id)
			if unit and Unit.alive(unit) then
				if CFG.DEAD_SEEK_MODE == "hide" then
					DeadSync.hide_unit_fallback(unit)
					hide_cnt = hide_cnt + 1
				else
					local ok_sync, did_corpse = pcall(function()
						-- 1) 用真实 health_state.constitution 复核是否已死（覆盖载具等特殊 constitution）
						local is_really_dead = true
						if EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "health") then
							local hst = EntityAux.state(unit, "health")
							if raw_type(hst) == "table" then
								local con = raw_type(hst.constitution) == "number" and hst.constitution or 0
								local hp = raw_type(item.hp) == "number" and item.hp or hst.hitpoints
								if raw_type(hp) == "number" and hp > con then
									is_really_dead = false
								else
									hst.hitpoints = hp or con
									hst.predicted_hitpoints = hst.hitpoints
									-- 置 old_hitpoints = constitution 确保原版 HealthComponent.update_slaves 不触发 on_dead 惨叫/血花
									hst.old_hitpoints = con
									hst.is_dead = true
								end
							end
						end
						if not is_really_dead then
							return false
						end

						-- 1b) 这次拖进度新建的、已经死了的敌人：直接藏起来，不播任何 flow（不冒烟、不倒地）。
						-- 录像里敌人死后数据只多留约 4 秒就删（2026-11-27 那局 21 秒死、25 秒删），而且常是被炸碎的（原局根本没尸体），
						-- 新建单位上原版倒地动作又不生效（站着不动）。藏起来最接近"那一刻的真实样子"，用户 2026-11-28 同意。
						if not item.reused and CFG.SEEK_NEW_DEAD_MODE == "hide"
							and EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "enemy") then
							local hst2 = EntityAux.has_component(unit, "health") and EntityAux.state(unit, "health")
							if raw_type(hst2) == "table" then
								-- old_hitpoints = 当前血量：原版 update_slaves 不再进血量变化分支（不发 on_hitpoints_changed / set_dead）
								hst2.old_hitpoints = hst2.hitpoints
							end
							local est2 = EntityAux.state(unit, "enemy")
							if raw_type(est2) == "table" then
								-- was_dead 与 is_dead 一致：EnemyComponent.update_slaves 不再播 death
								est2.was_dead = true
								est2.actors_destroyed = true
							end
							DeadSync.hide_unit_fallback(unit)
							return "hidden"
						end

						-- 2) 静默切换热加入死态 flow（set_dead 不放惨叫与血花）
						pcall(Unit.flow_event, unit, "set_dead")
						if Unit.set_flow_variable then
							pcall(Unit.set_flow_variable, unit, "is_dead", true)
						end

						-- 3) 敌怪：清非物理碰撞体 + 触发 death 动画 + 登记腐烂；不支持 death 动画则退回隐藏
						if EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "enemy") then
							-- 这次拖进度新建的虫子：出场动画已在 setup_slave 跳过，倒地交给原版 EnemyComponent.update_slaves
							-- （它看到 is_dead 变真会自己播 death 并登记腐烂）。在刚建好的单位上直接播 death 会被出场状态盖掉，
							-- 2026-11-27 实测表现为站着不动的虫子。
							if not item.reused then
								R.dead_watch = R.dead_watch or { t0 = os.clock(), units = {} }
								local w = R.dead_watch.units
								if #w < 4 then
									w[#w + 1] = { unit = unit, gid = item.go_id, z0 = Unit.world_position(unit, 0).z }
								end
								return true
							end
							local est = EntityAux.state(unit, "enemy")
							if raw_type(est) == "table" then
								est.was_dead = true
							end
							-- 不再自己 Unit.destroy_actor 拆碰撞体：原版 EnemyComponent.update_slaves 看到已死会按
							-- collision_removal_delay 自己拆（enemy_component.lua:1086-1097）。2026-11-28 客机录像快进后
							-- 物理引擎每帧更新碰撞体时读到空指针闪退，这条路径只在那次触发过，最可疑。
							local has_asm = Unit.has_animation_state_machine and Unit.has_animation_state_machine(unit)
							local has_ev = has_asm and Unit.has_animation_event and Unit.has_animation_event(unit, "death")
							if has_ev then
								trigger_death_anim_safely(unit, "death")
								if dm and dm.predict_decay then
									pcall(dm.predict_decay, dm, unit)
								end
								return true
							else
								DeadSync.hide_unit_fallback(unit)
								return false
							end
						end

						-- 4) 潜兵：解除载具链接 + 移出环境区防 EnvironmentAreaManager 断言崩 + 关手电 + 先复位体型缩放 + 补发 ragdoll_die
						-- 【源码】lua__components__character_component.lua:698-713 / lua__managers__environment_area_manager.lua:176,226
						if EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "character") then
							local cst = EntityAux.state(unit, "character")
							if raw_type(cst) == "table" then
								cst.was_dead = true
								cst.is_seated = false
								cst.seat_info = nil
								if cst.use_flashlight and cst.flashlight_enabled then
									cst.flashlight_enabled = false
									pcall(Unit.flow_event, unit, "flashlight_off")
								end
							end
							local eam = sg and sg.environment_area_manager
							if eam and raw_type(eam.remove_unit_from_all) == "function" then
								pcall(eam.remove_unit_from_all, eam, unit)
							end
							if world and World.unlink_unit then
								pcall(World.unlink_unit, world, unit)
							end
							local has_asm = Unit.has_animation_state_machine and Unit.has_animation_state_machine(unit)
							local has_ev = has_asm and Unit.has_animation_event and Unit.has_animation_event(unit, "ragdoll_die")
							if has_ev then
								trigger_death_anim_safely(unit, "ragdoll_die")
								return true
							else
								DeadSync.hide_unit_fallback(unit)
								return false
							end
						end

						-- 5) 其他带血量动态实体（载具/炮塔/建筑等）：载具先走安全复位防 2.5× 动态残骸崩 PhysX，再触发 death 动画
						if EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "vehicle") then
							local cm_v = rawget(_G, "CustomModifiersMod")
							if raw_type(cm_v) == "table" and raw_type(cm_v._reset_vehicle_scale_for_death) == "function" then
								pcall(cm_v._reset_vehicle_scale_for_death, unit, world_proxy)
							end
						end
						if Unit.has_animation_state_machine and Unit.has_animation_state_machine(unit)
							and Unit.has_animation_event and Unit.has_animation_event(unit, "death") then
							trigger_death_anim_safely(unit, "death")
						end
						return true
					end)
					if ok_sync and did_corpse == "hidden" then
						hide_cnt = hide_cnt + 1
					elseif ok_sync and did_corpse then
						corpse_cnt = corpse_cnt + 1
					elseif not ok_sync then
						DeadSync.hide_unit_fallback(unit)
						hide_cnt = hide_cnt + 1
					else
						hide_cnt = hide_cnt + 1
					end
				end
			end
		end

		if corpse_cnt > 0 then
			R.post_seek_dead_nudge = CFG.DEAD_SEEK_NUDGE_FRAMES
		end
		-- 带上第几次拖进度，免得日志 60 秒内同样内容只记一次（hb_log.lua）把后面几次吞掉
		local seek_no = R.player and R.player.stats and R.player.stats.seeks or 0
		log_msg(sformat("Seek 已死单位同步: 第%d次 尸体=%d 隐藏退路=%d 总计=%d 改站立出场=%d",
			seek_no, corpse_cnt, hide_cnt, #dead_list, R.dead_spawn_skips or 0), "INFO")
		R.dead_spawn_skips = 0
	end

	-- -------------------------------------------------------------------------
	-- 清理回放状态与异常安全退回飞船
	-- -------------------------------------------------------------------------
	local function cleanup_replay_state(keep_fake_lobby_until_menu)
		if R.scanner then
			pcall(R.scanner.close, R.scanner)
			R.scanner = nil
		end
		R.scanner_applied = false
		if R.player then
			pcall(R.player.close, R.player)
			R.player = nil
		end
		if R.nrec then
			pcall(R.nrec.close, R.nrec)
			R.nrec = nil
		end
		-- 恢复原版光标状态，防止回飞船后指针残留或锁死
		local cm = rawget(_G, "CursorManager")
		if raw_type(cm) == "table" then
			if cm.set_show_cursor then pcall(cm.set_show_cursor, cm, false) end
			if cm.set_clip_cursor then pcall(cm.set_clip_cursor, cm, false) end
		end
		R.ui.bar_visible = false
		R.ui.cursor_shown = false
		R.ui.dragging = false
		R.ui.esc_confirm_until = 0
		R.ui.toast_text = nil
		R.ui.toast_until = 0
		R.ui.play_icon_lit = false
		R.ui.play_icon_alpha = 0
		R.ui.play_icon_last_t = 0
		R.ui.prev_ended = false
		R.ui.prev_left_down = false
		R.ui.has_mouse = false
		local sg_prev = R.state_game
		-- 退出回放前恢复暂停的 TimpaniWorld 音频，避免返回飞船大厅后静音
		if R.audio_paused then
			R.audio_paused = false
			local tw_c = sg_prev and sg_prev.world_proxy and sg_prev.world_proxy.get_timpani_world
				and sg_prev.world_proxy:get_timpani_world()
			if tw_c and TimpaniWorld and TimpaniWorld.resume_all then
				pcall(TimpaniWorld.resume_all, tw_c, 0)
			end
		end
		local cm_c = rawget(_G, "CustomModifiersMod")
		if raw_type(cm_c) == "table" and raw_type(cm_c.cleanup_replay_visuals) == "function" then
			pcall(cm_c.cleanup_replay_visuals, sg_prev)
		end
		R.vsession = nil
		R.state_game = nil
		R.router = nil
		R.spawner = nil
		R.in_game = false
		R.has_faded_in = false
		R.snapped_first_char = false
		R.cam_follow_av = nil
		R.cam_snap_pending = false
		R.default_cam_slot = 1
		R.cam_last_follow_slot = 1
		R.shared_cam_dist = nil
		R.shared_cam_submode = nil
		R.logged_cam_follow_fix = false
		R.logged_cam_follow_mul = false
		R.logged_cam_upd_err = false
		R.has_8p_slots = false
		R.light_on = false
		R.hud_hidden = false
		R.hud_was_hidden_by_us = false
		R.hud_panel_rects = {}
		R.cur_hud_slot = nil
		R.replay_cmod = nil
		R.replay_bal = false
		R.replay_split = false
		R.replay_perks = nil
		R.hb_state = nil
		R.pending_kills = nil
		R.dead_watch = nil
		R.sim_dt = 0
		R.real_dt = 0
		R.solo_lives_snap_pending = false
		R.solo_lives_scan_synced = false
		R.logged_objective_release = false
		R.logged_objective_release_err = false
		R.replay_artillery_units = {}
		R.logged_light_err = false
		R.chat_open = false
		R.logged_chat_seek_err = false
		R.fade_in_timer = 0
		R.post_seek_nudge_frames = 0
		R.post_seek_dead_nudge = 0
		R.suppress_death_fx = false
		R.suppress_obj_banner_frames = 0
		R.level_orig_info = {}
		R.level_unit_to_id = {}
		R.hidden_level_ids = {}
		R.wrecked_level_ids = {}
		R.dirty_level_ids = {}
		R.unit_level_override = {}
		R.level_obj_meta = {}
		R.objective_names = {}
		R.active = false
		-- 与 R.install_replay_hooks 成对：正常退出 / abort_replay / 切状态失败兜底 / shutdown 都走这里，绝不漏卸
		if raw_type(R.uninstall_replay_hooks) == "function" then
			local ok_uh, err_uh = pcall(R.uninstall_replay_hooks)
			if not ok_uh then
				log_msg("还原回放基础层钩子出错: " .. tostring(err_uh), "ERROR")
			end
		end
		unguard_create_actor()
		if not keep_fake_lobby_until_menu then
			R.lobby_fake = false
			R.exiting = false
		end
	end

	local function exit_replay_to_ship(reason)
		if R.exiting then return end
		R.exiting = true
		log_msg("退出回放返回飞船（原因: " .. tostring(reason or "user") .. "）", "INFO")
		-- 保留 lobby_fake 直到 StateGame.on_exit 完成，避免 on_exit 清空真实大厅数据
		local sm = Boot and Boot.state_machine
		if sm and sm.change_state then
			local ok, err = pcall(sm.change_state, sm, "transition", { wanted_state = "menu" })
			if not ok then
				log_msg("切回飞船失败: " .. tostring(err), "ERROR")
				cleanup_replay_state(false)
			end
		else
			cleanup_replay_state(false)
		end
	end

	local function abort_replay(err)
		log_msg("回放运行出错，自动止损返回飞船: " .. tostring(err), "ERROR")
		exit_replay_to_ship("error: " .. tostring(err))
	end

	-- -------------------------------------------------------------------------
	-- 镜头辅助：获取目标玩家位置 / 瞬移对齐镜头
	-- -------------------------------------------------------------------------
	local function find_player_avatar_by_slot(slot_idx)
		local sg = R.state_game
		if not sg then return nil end
		local players = sg.players
		if raw_type(players) ~= "table" then return nil end

		local function avatar_of(pinfo)
			if raw_type(pinfo) == "table" and pinfo.player_go and pinfo.player_go:exists() then
				local av = pinfo.player_go:get("avatar_unit")
				if av and Unit.alive(av) then
					return av
				end
			end
			return nil
		end

		local direct = players[slot_idx]
		if raw_type(direct) == "table" and direct.player_go and direct.player_go:exists() then
			local ok_i, idx = pcall(direct.player_go.get, direct.player_go, "index")
			if not ok_i or raw_type(idx) ~= "number" or floor(idx) == slot_idx then
				return avatar_of(direct)
			end
		end
		-- 兜底按 player_go:get("index") 匹配，防止重排/热加入槽位索引与数组下标不一致
		for i = 1, #players do
			local pinfo = players[i]
			if raw_type(pinfo) == "table" and pinfo.player_go and pinfo.player_go:exists() then
				local ok_i, idx = pcall(pinfo.player_go.get, pinfo.player_go, "index")
				if ok_i and raw_type(idx) == "number" and floor(idx) == slot_idx then
					return avatar_of(pinfo)
				end
			end
		end
		return avatar_of(direct)
	end

	-- 获取玩家当前应跟随的镜头单位（乘载具/机甲时优先跟载具单位，否则跟人物本体）
	local function find_player_camera_unit_by_slot(slot_idx)
		local av = find_player_avatar_by_slot(slot_idx)
		if not av then return nil, nil end
		local ea = rawget(_G, "EntityAux")
		if raw_type(ea) == "table" and raw_type(ea.state) == "function" then
			local ok_c, cst = pcall(ea.state, av, "character")
			if ok_c and raw_type(cst) == "table" and cst.current_seat_unit and Unit.alive(cst.current_seat_unit) then
				return cst.current_seat_unit, av
			end
		end
		return av, av
	end

	local function safe_unit_xy(u)
		if not u or not Unit.alive(u) then return nil, nil end
		local ok, p = pcall(Unit.world_position, u, 0)
		if ok and p then
			local x, y = Vector3.to_elements(p)
			if raw_type(x) == "number" and raw_type(y) == "number" then
				return x, y
			end
		end
		return nil, nil
	end

	local function sanitize_target_props(props)
		if raw_type(props) == "table" and not CoreUtil.is_peer_mode_wire(props) then
			return props
		end
		return { look_ahead = 0, bias = 1, is_reverse = false }
	end

	-- 收集当前所有活着玩家的镜头单位与坐标（按槽位升序，供公共视角在全员分屏时规划）
	local function collect_live_player_units(saved_targets)
		local sg = R.state_game
		local players = sg and sg.players
		if raw_type(players) ~= "table" then return {} end
		local out = {}
		local max_slot = mmax(#players, CFG.MP8_MAX_PLAYERS)
		for slot = 1, max_slot do
			local focus_u = find_player_camera_unit_by_slot(slot)
			if focus_u then
				local x, y = safe_unit_xy(focus_u)
				if x and y then
					local raw_p = raw_type(saved_targets) == "table" and saved_targets[focus_u] or nil
					out[#out + 1] = {
						unit = focus_u,
						slot = slot,
						x = x,
						y = y,
						props = sanitize_target_props(raw_p),
					}
				end
			end
		end
		return out
	end

	-- 收集当前所有活着玩家的 avatar_unit（保留供淡入/过渡就绪判断使用）
	local function collect_live_player_avatars(saved_targets)
		local sg = R.state_game
		local players = sg and sg.players
		if raw_type(players) ~= "table" then return nil, 0 end
		local out = {}
		local cnt = 0
		for i = 1, #players do
			local av = find_player_avatar_by_slot(i)
			if av then
				out[av] = sanitize_target_props(raw_type(saved_targets) == "table" and saved_targets[av] or nil)
				cnt = cnt + 1
			end
		end
		return out, cnt
	end

	local function get_preferred_camera_pos(fallback_kf_pos)
		local sg = R.state_game
		if R.cam_mode >= 1 and R.cam_mode <= CFG.MP8_MAX_PLAYERS then
			local focus_u = find_player_camera_unit_by_slot(R.cam_mode)
			if focus_u then
				local x, y = safe_unit_xy(focus_u)
				if x and y then return x, y end
			end
		else
			-- 公共视角优先对准原版 camera_target 活跃组，若为空（全员分屏）则对准默认槽位（录像拥有者/1号位）
			local cm = rawget(_G, "CameraManager")
			local saved = cm and cm.targets
			local vt = {}
			if raw_type(saved) == "table" then
				for u, props in pairs(saved) do
					if not CoreUtil.is_peer_mode_wire(props) then
						local x, y = safe_unit_xy(u)
						if x and y then
							vt[#vt + 1] = { unit = u, x = x, y = y, props = props }
						end
					end
				end
			end
			local lu = collect_live_player_units(saved)
			local anchor = (R.default_cam_slot and R.default_cam_slot >= 1) and R.default_cam_slot or 1
			local plan = CoreUtil.compute_shared_cam_plan(vt, lu, anchor)
			if plan and #plan.targets > 0 then
				local sx, sy = 0, 0
				for i = 1, #plan.targets do
					sx = sx + plan.targets[i].x
					sy = sy + plan.targets[i].y
				end
				return sx / #plan.targets, sy / #plan.targets
			end
		end
		if sg and sg.entity_manager then
			local ok, chars = pcall(sg.entity_manager.get_slave_entities, sg.entity_manager, "character")
			if ok and raw_type(chars) == "table" then
				local sx, sy, cnt = 0, 0, 0
				for unit in pairs(chars) do
					if Unit.alive(unit) then
						local x, y = safe_unit_xy(unit)
						if x and y then
							sx = sx + x
							sy = sy + y
							cnt = cnt + 1
						end
					end
				end
				if cnt > 0 then
					return sx / cnt, sy / cnt
				end
			end
		end
		if fallback_kf_pos and raw_type(fallback_kf_pos) == "table" then
			return fallback_kf_pos.x or 0, fallback_kf_pos.y or 0
		end
		return nil, nil
	end

	local function snap_camera_now(fallback_kf_pos)
		local cm = rawget(_G, "CameraManager")
		if not cm or not cm.set_position then return end
		local x, y = get_preferred_camera_pos(fallback_kf_pos)
		if x and y then
			local z = rawget(_G, "IS_PSVITA") and CFG.CAMERA_VITA_Z or CFG.CAMERA_DEFAULT_Z
			pcall(cm.set_position, cm, Vector3(x, y, z))
		end
	end

	local function update_cam_label()
		local live_players = R.state_game and R.state_game.players
		local roster = R.nrec and R.nrec.roster
		R.cam_label = CoreUtil.format_cam_label(R.cam_mode, live_players, roster)
	end

	-- -------------------------------------------------------------------------
	-- 构建回放适配器（连接纯 Lua ReplayPlayer 与 HD1 3D 世界）
	-- -------------------------------------------------------------------------
	local function dispatch_rpc_to_receiver(rname, sender, args, arg_count)
		local router = R.router
		if not router or not router.receiver then return end
		local fn = router.receiver[rname]
		if raw_type(fn) ~= "function" then
			return
		end
		local n = arg_count or #args
		if n == 0 then
			local ok, err = pcall(fn, router.receiver, sender)
			if not ok then log_msg("RPC 执行异常(" .. tostring(rname) .. "): " .. tostring(err), "WARN") end
			return
		end
		local margs = {}
		for i = 1, n do
			margs[i] = materialize_engine_value(args[i])
		end
		local ok, err = pcall(fn, router.receiver, sender, unpack_fn(margs, 1, n))
		if not ok then
			log_msg("RPC 执行异常(" .. tostring(rname) .. "): " .. tostring(err), "WARN")
		elseif rname == "rpc_text_chat" then
			-- 顺序播放给原版刚插进 TextChat.history[1] 的消息打上回放时间标记，供扫描器未扫完时回拖过滤
			pcall(function()
				local tc = R.state_game and R.state_game.text_chat
				local hist = tc and tc.history
				if raw_type(hist) == "table" and raw_type(hist[1]) == "table" and hist[1].hb_t_ms == nil then
					hist[1].hb_t_ms = (R.player and R.player.stream_t_ms) or (R.player and R.player.time_ms) or 0
				end
			end)
		end
	end

	-- 拖进度后按回放时间同步原版 TextChat.history（扫描器扫完则全量重建；未扫完则先删掉 hb_t_ms > target_ms）
	-- 【源码】lua__widgets__text_chat.lua:551-594
	local function sync_chat_history_after_seek(target_ms)
		local ok, err = pcall(function()
			local sg = R.state_game
			local tc = sg and sg.text_chat
			if not tc or raw_type(tc.history) ~= "table" then return end
			local hist = tc.history
			local sc = R.scanner
			if sc and sc.done and raw_type(sc.chat_msgs) == "table" then
				local picked = CoreUtil.chat_upto(sc.chat_msgs, target_ms, CFG.CHAT_HISTORY_MAX)
				for i = #hist, 1, -1 do
					hist[i] = nil
				end
				local game_time = rawget(_G, "GAME_TIME")
				if raw_type(game_time) ~= "number" then game_time = 0 end
				local ts_expired = game_time - CFG.CHAT_EXPIRED_OFFSET_SEC
				local my_peer_id = "__local_spectator__"
				local net = rawget(_G, "Network")
				if raw_type(net) == "table" and raw_type(net.peer_id) == "function" then
					local ok_p, pid = pcall(net.peer_id)
					if ok_p and pid ~= nil then my_peer_id = pid end
				end
				local gs = rawget(_G, "GameSettings")
				local pcolors = raw_type(gs) == "table" and gs.player_colors or nil
				local live_players = sg.players
				local roster = R.nrec and R.nrec.roster
				local mul = CFG.CHAT_COLOR_MUL

				for i = 1, #picked do
					local m = picked[i]
					local slot = m.slot
					local pname = (raw_type(m.name) == "string" and m.name ~= "") and m.name or nil
					if not pname and raw_type(live_players) == "table" and raw_type(slot) == "number" then
						local pinfo = live_players[slot]
						if raw_type(pinfo) == "table" and pinfo.player_go and pinfo.player_go.exists and pinfo.player_go.get then
							local ok_e, ex = pcall(pinfo.player_go.exists, pinfo.player_go)
							if ok_e and ex then
								local ok_n, nm = pcall(pinfo.player_go.get, pinfo.player_go, "name")
								if ok_n and raw_type(nm) == "string" and nm ~= "" then
									pname = nm
								end
							end
						end
					end
					if not pname and raw_type(roster) == "table" and raw_type(slot) == "number" then
						for j = 1, #roster do
							local rp = roster[j]
							if raw_type(rp) == "table" and rp.slot_index == slot and raw_type(rp.name) == "string" and rp.name ~= "" then
								pname = rp.name
								break
							end
						end
					end
					if not pname then
						pname = "P" .. tostring(slot or "?")
					end

					local pc = { 255, 255, 255 }
					local col = (raw_type(pcolors) == "table" and raw_type(slot) == "number") and pcolors[slot] or nil
					if raw_type(col) == "table" and raw_type(col.y) == "number" and raw_type(col.z) == "number" and raw_type(col.w) == "number" then
						pc = {
							mmin(255, mmax(0, col.y * mul)),
							mmin(255, mmax(0, col.z * mul)),
							mmin(255, mmax(0, col.w * mul)),
						}
					end

					local stext = m.text
					if raw_type(tc.short_text) == "function" then
						local ok_s, res_s = pcall(tc.short_text, tc, m.text)
						if ok_s and raw_type(res_s) == "string" then
							stext = res_s
						end
					end

					hist[i] = {
						peer_id = my_peer_id,
						always_show = false,
						avatar_unit = nil,
						player_name = pname,
						text = pname .. ": " .. m.text,
						short_text = stext,
						time_stamp = ts_expired,
						player_color = pc,
						hb_t_ms = m.t_ms,
					}
				end
				tc.scroll_y = 0
				if #sc.chat_msgs > 0 then
					log_msg(sformat("Seek 重建消息记录: target=%.2fs 显示 %d/%d 条", target_ms / 1000, #picked, #sc.chat_msgs), "INFO")
				end
			else
				-- 扫描器尚未扫完：退而求其次，删除晚于 target_ms 的已有记录
				local removed = 0
				for i = #hist, 1, -1 do
					local e = hist[i]
					if raw_type(e) == "table" and raw_type(e.hb_t_ms) == "number" and e.hb_t_ms > target_ms then
						tremove(hist, i)
						removed = removed + 1
					end
				end
				if removed > 0 then
					log_msg(sformat("Seek 裁剪未扫完消息记录: target=%.2fs 删除 %d 条", target_ms / 1000, removed), "INFO")
				end
			end
		end)
		if not ok and not R.logged_chat_seek_err then
			R.logged_chat_seek_err = true
			log_msg("Seek 同步消息记录出错: " .. tostring(err), "WARN")
		end
	end

	-- 2026-11-27 实测修：任务交互物件（发射平台、终端等）的 slave 建好后卡在 waiting_for_sync，
	-- 要等房主发 rpc_on_game_object_sync_received（原版 StateGame 在队友同步完成后发）。
	-- 单人录像里房主没有队友，录不到这句，所以回放里补发：发现有物件在等，就以它的主人名义发一次。
	local function replay_release_waiting_objectives()
		local sg = R.state_game
		local em = sg and sg.entity_manager
		if not em or not em.get_slave_entities then return end
		local ok, slaves = pcall(em.get_slave_entities, em, "objective_interact_object")
		if not ok or raw_type(slaves) ~= "table" then return end
		local senders
		for unit, ext in pairs(slaves) do
			local st = raw_type(ext) == "table" and ext.state
			if st and st.waiting_for_sync and Unit.alive(unit) then
				local ok_o, owner = pcall(EntityAux.owner, unit)
				if ok_o and owner ~= nil then
					senders = senders or {}
					senders[owner] = true
				end
			end
		end
		if senders then
			for owner in pairs(senders) do
				dispatch_rpc_to_receiver("rpc_on_game_object_sync_received", owner, {}, 0)
			end
			if not R.logged_objective_release then
				R.logged_objective_release = true
				log_msg("补发任务物件同步完成信号（单人录像里没有）", "INFO")
			end
		end
		-- 热加入/首帧防孤儿空投仓：已闭合(drop_state==3)但内部箱子已销毁的空投仓若保留旧 stratagem_unit_goid，
		-- 原版 HellpodComponent.update_slaves:87-92 会每帧直接 break，永远卡在红色 T 形未初始化占位箭头模型。
		local es = sg.entity_storage
		if es and raw_type(es.unit) == "function" then
			local ok_hp, hpods = pcall(em.get_slave_entities, em, "hellpod")
			if ok_hp and raw_type(hpods) == "table" then
				local inv_goid = rawget(_G, "INVALID_GAME_OBJECT_ID")
				for _, ext in pairs(hpods) do
					local st = raw_type(ext) == "table" and ext.state
					if raw_type(st) == "table" and not st.is_initialized and st.drop_state == 3
						and not st.stratagem_unit and st.stratagem_unit_goid ~= nil and st.stratagem_unit_goid ~= inv_goid then
						local ok_u, su = pcall(es.unit, es, st.stratagem_unit_goid)
						if not ok_u or not su then
							st.stratagem_unit_goid = inv_goid
						end
					end
				end
			end
		end
	end

	local function build_runtime_adapter()
		return {
			on_go_created = function(go_id, owner_peer, _kind, go_type)
				if go_type == "player_mission" and R.vsession and R.state_game and raw_type(R.state_game.players) == "table" then
					local obj = R.vsession.objects[go_id]
					local slot = obj and obj.fields and obj.fields.index
					local cap = #R.state_game.players
					if raw_type(slot) == "number" and (slot < 1 or slot > cap) then
						abort_replay(sformat("录像出现第 %d 号玩家，但当前游戏只有 %d 个位置；请开启 8 人房间后重开游戏再播", slot, cap))
						return
					end
				end
				local router = R.router
				if router and router.receiver and router.receiver.game_object_created then
					local ok, err = pcall(router.receiver.game_object_created, router.receiver, go_id, owner_peer)
					if not ok then
						log_msg("game_object_created 异常 go_id=" .. tostring(go_id) .. ": " .. tostring(err), "WARN")
					end
				end
				if go_type == "player_mission" and R.cam_mode > 0 then
					update_cam_label()
				end
			end,
			on_go_destroyed = function(go_id, destroyer_peer)
				local router = R.router
				if router and router.receiver and router.receiver.game_object_destroyed then
					local ok, err = pcall(router.receiver.game_object_destroyed, router.receiver, go_id, destroyer_peer)
					if not ok then
						log_msg("game_object_destroyed 异常 go_id=" .. tostring(go_id) .. ": " .. tostring(err), "WARN")
					end
				end
			end,
			on_rpc = function(rname, sender, args, arg_count)
				dispatch_rpc_to_receiver(rname, sender, args, arg_count)
			end,
			on_mission_done = function(completed, _sender)
				log_msg("回放收到任务结束信号: " .. (completed and "任务完成" or "任务失败") .. "（已拦截结算跳转，可继续拖进度条）", "INFO")
			end,
			on_sync_deleted_level = function(lid)
				hide_level_unit_by_id(lid)
			end,
			on_restore_level = function(lid)
				restore_level_unit_by_id(lid)
			end,
			on_recover_level_unit = function(lid)
				LevelRec.recover_level_unit(lid)
			end,
			on_recover_wrecked_level = function(lid)
				LevelRec.recover_level_unit(lid)
			end,
			on_level_dirty = function(lid, _t_ms)
				if raw_type(lid) == "number" then
					R.dirty_level_ids[lid] = true
				end
			end,
			is_unit_dead_for_revive = function(gid, new_obj)
				local sg = R.state_game
				local es = sg and sg.entity_storage
				if not es then return false end
				local unit = es:unit(gid)
				if not unit or not Unit.alive(unit) then return true end
				if EntityAux and EntityAux.has_component and EntityAux.has_component(unit, "health") then
					local ok, hst = pcall(EntityAux.state, unit, "health")
					if ok and raw_type(hst) == "table" then
						if hst.is_dead then
							return true
						end
						-- 坦克（cyborg_ifv）等单位没有 on_revive 流事件，断带/倒地后往回拖到 hp > 0 时重建干净单位
						if hst.is_downed and EntityAux.has_component(unit, "enemy") then
							local nhp = new_obj and new_obj.fields and new_obj.fields.hitpoints
							if raw_type(nhp) == "number" and nhp > 0 then
								return true
							end
						end
					end
				end
				return false
			end,
			is_level_wrecked = function(lid)
				return R.wrecked_level_ids[lid] == true
			end,
			is_level_dirty = function(lid)
				return R.dirty_level_ids[lid] == true or R.wrecked_level_ids[lid] == true
			end,
			on_sync_dead_units = function(dead_list)
				DeadSync.sync_dead_units(dead_list)
			end,
			defer_dead_kill = function(obj)
				if CFG.SEEK_NEW_DEAD_MODE ~= "replay_kill" then return false end
				-- 只管敌人（类型名以 entity_enemy_ 开头；潜兵、载具名里的 enemy_target 不算）
				return obj.kind == 1 and raw_type(obj.go_type) == "string" and sfind(obj.go_type, "^entity_enemy_") ~= nil
			end,
			on_deferred_kills = function(list)
				R.pending_kills = { list = list, frames = CFG.DEFERRED_KILL_FRAMES }
			end,
			on_sync_objectives_after_seek = function(target_objs, mstate_map)
				LevelRec.sync_objectives_after_seek(target_objs, mstate_map)
			end,
			on_unit_pose_snap = function(gid, fields_or_pos, maybe_rot)
				local sg = R.state_game
				local es = sg and sg.entity_storage
				if not es then return end
				local unit = es:unit(gid)
				if not unit or not Unit.alive(unit) then return end
				if raw_type(R.seek_clean) == "table" and raw_type(R.seek_clean.snap_pose) == "function" then
					R.seek_clean.snap_pose(unit, fields_or_pos, maybe_rot)
				else
					local pos_shadow = (raw_type(fields_or_pos) == "table" and fields_or_pos._nt == "v3") and fields_or_pos
						or (raw_type(fields_or_pos) == "table" and fields_or_pos.position)
					if pos_shadow and raw_type(pos_shadow) == "table" and pos_shadow._nt == "v3" then
						pcall(Unit.set_local_position, unit, 0, Vector3(pos_shadow.x, pos_shadow.y, pos_shadow.z))
					end
					local rot_shadow = (raw_type(maybe_rot) == "table" and maybe_rot._nt == "q") and maybe_rot
						or (raw_type(fields_or_pos) == "table" and fields_or_pos.rotation)
					if rot_shadow and raw_type(rot_shadow) == "table" and rot_shadow._nt == "q" then
						pcall(Unit.set_local_rotation, unit, 0, Quaternion.from_elements(rot_shadow.x, rot_shadow.y, rot_shadow.z, rot_shadow.w))
					end
				end
			end,
			on_prepare_seek = function(_target_ms, _kf_ms)
				R.suppress_death_fx = true
				-- Seek 会销毁并重建大量实体，先清空 CustomModifiersMod 的 Unit 键缩放/布娃娃缓存，防残留旧句柄干扰新帧
				local cm_s = rawget(_G, "CustomModifiersMod")
				if raw_type(cm_s) == "table" and raw_type(cm_s.clear_replay_unit_caches) == "function" then
					pcall(cm_s.clear_replay_unit_caches)
				end
				local sg = R.state_game
				if not sg then return end
				-- Seek 前清空所有武器从机的换弹 HUD 进度，防拖进度残留旧换弹条
				if raw_type(R.reload_sync) == "table" and raw_type(R.reload_sync.clear_all) == "function" then
					R.reload_sync.clear_all(sg)
				end
				-- Seek 全面清扫：循环音效、敌怪/武器/载具/炮塔/技能残留粒子与原始子单位、管理器与 HUD 瞬态缓存
				if raw_type(R.seek_clean) == "table" and raw_type(R.seek_clean.prepare) == "function" then
					local ok_sc, err_sc = pcall(R.seek_clean.prepare, sg)
					if not ok_sc then
						log_msg("Seek 前置清扫异常: " .. tostring(err_sc), "WARN")
					end
				end
				R.solo_lives_snap_pending = true
				R.solo_lives_scan_synced = false
				-- 修正：清理 DecayManager 真实字段 decays / predicted_decays（【源码】lua__managers__decay_manager.lua:6-7）
				local dm = sg.decay_manager
				if dm then
					if raw_type(dm.decays) == "table" then
						for k in pairs(dm.decays) do dm.decays[k] = nil end
					end
					if raw_type(dm.predicted_decays) == "table" then
						for k in pairs(dm.predicted_decays) do dm.predicted_decays[k] = nil end
					end
				end
				-- 重置任务管理器横幅和完成态（随后由目标时刻对象与 Section 2 重新同步）
				local mm = sg.mission_manager
				if mm then
					mm.objectives_done_info = {}
					mm.objective_done_display_state = 0
					mm.objective_done_display_timer = 0
					mm.is_extracting = false
					mm.extraction_done = false
					mm.mission_completed = false
					mm.all_objectives_done = false
					mm.was_all_objectives_done = false
					mm.objective_found_timer = 0
					mm.objective_done_text = nil
					mm.objective_done_state = nil
					mm.found_hidden_objectives = {}
				end
				-- 若之前进入过 game_over / fade_out，立刻恢复画面
				sg.wants_exit = false
				sg.game_state = "ingame"
				if sg.fade_manager then
					sg.fade_manager:set_fade_level(0)
				end
				R.has_faded_in = true
			end,
			on_hb_state = function(hb_st)
				R.hb_state = hb_st
				local cm_s = rawget(_G, "CustomModifiersMod")
				if raw_type(cm_s) == "table" then
					cm_s._replay_scale_acc = 1.0
				end
			end,
			on_finish_seek = function(target_ms, camera_pos, _outcome)
				R.post_seek_nudge_frames = 2 -- 【暂定】暂停态拖进度条后给 2 帧微步进让新单位完成组件注册与位姿渲染
				R.suppress_obj_banner_frames = CFG.SEEK_OBJ_BANNER_SUPPRESS_FRAMES
				local cm_s = rawget(_G, "CustomModifiersMod")
				if raw_type(cm_s) == "table" then
					cm_s._replay_scale_acc = 1.0
				end
				-- 立即放行新创建的任务交互物件，避免卡在 waiting_for_sync
				pcall(replay_release_waiting_objectives)
				-- Seek 后置基线对齐：同步炮塔弹药/电弧与激光热量/机甲火箭/交互阶段/隐身/座舱直连/激光瞄准防空崩/空袭与炸药计时
				if raw_type(R.seek_clean) == "table" and raw_type(R.seek_clean.finish) == "function" and R.state_game then
					local ok_sf, err_sf = pcall(R.seek_clean.finish, R.state_game, target_ms)
					if not ok_sf then
						log_msg("Seek 后置对齐异常: " .. tostring(err_sf), "WARN")
					end
				end
				-- 按目标回放时间重建/裁剪聊天消息记录
				sync_chat_history_after_seek(target_ms)
				-- 拖进度完成：正在跟人时走下一帧原版跟随直接到位（interp=1/dt），仅找不到要跟的人时用 snap_camera_now 兜底
				R.solo_lives_snap_pending = true
				R.cam_follow_av = nil
				R.cam_snap_pending = true
				local has_cam_target = false
				if R.cam_mode >= 1 and R.cam_mode <= CFG.MP8_MAX_PLAYERS then
					has_cam_target = (find_player_avatar_by_slot(R.cam_mode) ~= nil)
				else
					local _t, cnt = collect_live_player_avatars(nil)
					has_cam_target = (cnt > 0)
				end
				if not has_cam_target then
					snap_camera_now(camera_pos)
				end
				log_msg(sformat("Seek 完成 -> %.2fs (objs=%d)", target_ms / 1000, R.vsession and (function()
					local c = 0
					for _ in pairs(R.vsession.objects) do c = c + 1 end
					return c
				end)() or 0), "INFO")
			end,
		}
	end

	-- -------------------------------------------------------------------------
	-- 从飞船大厅进入回放（单人安全底线 + StateMissionStart 参数组装）
	-- -------------------------------------------------------------------------
	local function check_solo_safety_floor(menu_state)
		if not menu_state then
			return false, "无 StateMenu 实例"
		end
		if not menu_state.is_server then
			return false, "非本地飞船房主（可能已加入他人房间）"
		end
		local ms = menu_state.menu_state
		if ms ~= nil and ms ~= CFG.MENU_STATE_INVALID and ms ~= CFG.MENU_STATE_HOST_IN_CAMPAIGN then
			return false, "飞船正处于选装/发车流程中 (menu_state=" .. tostring(ms) .. ")"
		end
		local ng = rawget(_G, "NetworkGlobal")
		local lobby = ng and ng.lobby
		if lobby and lobby.num_members then
			local ok_m, num_m = pcall(lobby.num_members, lobby)
			if ok_m and raw_type(num_m) == "number" and num_m > 1 then
				return false, "当前真实大厅有其他成员 (num_members=" .. tostring(num_m) .. ")"
			end
		end
		if menu_state.get_active_players then
			local ok_p, plist = pcall(menu_state.get_active_players, menu_state)
			if ok_p and raw_type(plist) == "table" then
				for i = 1, #plist do
					local p = plist[i]
					if raw_type(p) == "table" and not p.owned then
						return false, "检测到远端真人队友在飞船上"
					end
				end
			end
		end
		return true
	end

	local function local_player_slot_capacity(menu_state)
		local hb8 = rawget(_G, "HellBox8P")
		local eight_on = (raw_type(hb8) == "table" and hb8.on == true)
		local cap = eight_on and CFG.MP8_MAX_PLAYERS or CFG.VANILLA_MAX_PLAYERS
		if raw_type(menu_state) == "table" and raw_type(menu_state.players) == "table" and #menu_state.players >= 1 then
			cap = mmin(cap, #menu_state.players)
		end
		return cap
	end

	local function build_mission_start_active_players(nrec, map_peer)
		local out = {}
		local src = nrec.roster
		if not src or #src == 0 then
			src = nrec.header.initial_players or {}
		end
		src = CoreUtil.dedup_mission_start_players(src)
		for i = 1, #src do
			local p = src[i]
			out[#out + 1] = {
				player_index = p.slot_index or i,
				owned = false, -- 关键：绝不标为本地拥有，防止触发本地角色生成
				peer_id = map_peer(p.peer_id or p.owner_peer),
				xp = p.xp or 0,
				name = (p.name and p.name ~= "") and p.name or ("Player " .. tostring(p.slot_index or i)),
				using_random_loadout = p.using_random_loadout and true or false,
				pad_number = 0,
			}
		end
		return out
	end

	local function try_start_replay_from_menu(nrec_path)
		local sm = Boot and Boot.state_machine
		if not sm or sm:get_current_state_name() ~= "menu" then
			return
		end
		local menu_state = sm:get_current_state()
		local safe, reason = check_solo_safety_floor(menu_state)
		if not safe then
			log_msg("安全底线拦截回放启动：" .. tostring(reason), "WARN")
			return
		end

		ensure_schema_loaded()
		local nrec, err = NrecFile.open(nrec_path)
		if not nrec then
			log_msg("打开录像失败 (" .. tostring(nrec_path) .. "): " .. tostring(err), "ERROR")
			R.consumed_trigger_path = nrec_path
			return
		end

		local cap = local_player_slot_capacity(menu_state)
		local ok_cap, need_slots, cap_slots, cap_msg = CoreUtil.check_slot_capacity(nrec, cap)
		if not ok_cap then
			log_msg("拦截启动回放（槽位不足）: " .. tostring(cap_msg), "WARN")
			pcall(nrec.close, nrec)
			R.consumed_trigger_path = nrec_path
			consume_trigger_file()
			return
		end

		local real_peer = (Network and Network.peer_id and Network.peer_id()) and tostring(Network.peer_id()) or "__local_spectator__"
		local player = ReplayPlayer.new(nrec, {
			real_my_peer = real_peer,
			fields_arrays = R.fields_arrays,
			field_types = R.field_types,
			materialize = materialize_engine_value,
			default_for_type = default_engine_value_for_type,
			adapter = build_runtime_adapter(),
		})

		local hdr = nrec.header
		local active_players = build_mission_start_active_players(nrec, player.map_peer)
		-- 关键：.nrec 里 provinggrounds_seed == 0 表示普通关卡，必须转 nil（Lua 中 0 为真！）
		local pg_seed = (hdr.provinggrounds_seed and hdr.provinggrounds_seed ~= 0) and hdr.provinggrounds_seed or nil

		R.nrec = nrec
		R.player = player
		R.vsession = player.vsession
		R.active = true
		-- 回放专用高频基础层钩子：此刻装上，cleanup_replay_state 成对还原（2026-12-10 性能）
		if raw_type(R.install_replay_hooks) == "function" then
			local ok_ih, err_ih = pcall(R.install_replay_hooks)
			if not ok_ih then
				log_msg("装回放基础层钩子出错: " .. tostring(err_ih), "ERROR")
			end
		end
		R.lobby_fake = true
		R.in_game = false
		R.exiting = false
		R.has_faded_in = false
		R.fade_in_timer = 0
		R.has_8p_slots = (need_slots > CFG.VANILLA_MAX_PLAYERS)
		-- 解析录像头扩展项中的 200+ 修正参数、更好的战备平衡标志及玩家真实天赋映射（只读回放视图）
		local ext_map = raw_type(hdr.ext) == "table" and hdr.ext or {}
		local cm_mod = rawget(_G, "CustomModifiersMod")
		if raw_type(cm_mod) == "table" and raw_type(cm_mod.parse_replay_ext) == "function" then
			local ok_pe, parsed = pcall(cm_mod.parse_replay_ext, ext_map)
			R.replay_cmod = (ok_pe and raw_type(parsed) == "table") and parsed or nil
		else
			R.replay_cmod = nil
		end
		local bal_from_cmod = raw_type(R.replay_cmod) == "table"
			and raw_type(R.replay_cmod.mods) == "table"
			and R.replay_cmod.mods.better_gear_balance == true
		R.replay_bal = (ext_map.hb_bl_bal == "1") or bal_from_cmod
		R.replay_split = (ext_map.hb_bl_split == "1")
		R.replay_perks = CoreUtil.parse_replay_perks(ext_map.hb_bl_perks, player.map_peer)
		R.hb_state = nil
		-- 幂等注册回放状态栏提供者到 HellBoxBus（零修改 hellbox_bus.lua）
		local bus_r = rawget(_G, "HellBoxBus")
		if raw_type(bus_r) == "table" and raw_type(bus_r.hud_add) == "function" then
			pcall(bus_r.hud_add, "netplay_replay_hud", 50, function(_st, _now)
				return CoreUtil.build_replay_hud_lines(R, R.ui and R.ui.is_chinese == true)
			end)
		end
		-- 2026-12-02 用户定：默认公共视角（原游戏同屏，全员分屏分散时优先锚定录像拥有者/1号位），
		-- 支持点底部按钮/V 键在「公共↔跟随」切换，点任意玩家 HUD 卡片直接跟随该玩家
		local def_slot = CoreUtil.default_cam_slot(nrec.roster)
		R.default_cam_slot = (def_slot and def_slot >= 1) and def_slot or 1
		R.cam_last_follow_slot = R.default_cam_slot
		R.cam_mode = 0
		R.cam_follow_av = nil
		R.cam_snap_pending = true
		R.shared_cam_dist = nil
		R.shared_cam_submode = nil
		update_cam_label()
		R.consumed_trigger_path = nrec_path
		-- 需求 4：确认打开录像即将进入回放，立即删除 netplay.txt（失败则改名为 netplay-done.txt）
		consume_trigger_file()

		local host_display_name = "REPLAY"
		for i = 1, #active_players do
			if active_players[i].peer_id == player.virtual_host_peer and active_players[i].name ~= "" then
				host_display_name = active_players[i].name
				break
			end
		end
		if host_display_name == "REPLAY" and #active_players > 0 then
			host_display_name = active_players[1].name
		end

		log_msg(sformat(
			"启动回放: %s | role=%s hotjoin=%s hb_ghost=%s hb_obj=%s seed=%d pg=%s dur=%.1fs kfs=%d roster=%d(raw=%d) max_slot=%d cap=%d footer=%s",
			tostring(nrec_path),
			hdr.is_server and "host" or "client",
			tostring(hdr.hotjoined_game and true or false),
			tostring(hdr.is_hb_ghost and true or false),
			tostring(hdr.hb_custom_obj or "-"),
			hdr.mission_seed or 0,
			tostring(pg_seed),
			(nrec.duration_ms or 0) / 1000,
			#nrec.kf_index,
			#active_players,
			nrec.raw_roster_count or #active_players,
			need_slots,
			cap_slots,
			tostring(nrec.has_footer)
		), "INFO")

		local params = {
			wanted_state = "mission_start",
			mission_seed = hdr.mission_seed,
			provinggrounds_seed = pg_seed,
			planet_name = (hdr.planet_name and hdr.planet_name ~= "") and hdr.planet_name or "planet_super_earth",
			planet_region = hdr.planet_region or 1,
			planet_reward = hdr.planet_reward or 0,
			is_last_mission = hdr.is_last_mission and true or false,
			is_training = hdr.is_training and true or false,
			active_players = active_players,
			reserved_slots = {},
			game_id = hdr.game_id or "",
			host_name = host_display_name,
		}

		local ok_c, err_c = pcall(sm.change_state, sm, "transition", params)
		if not ok_c then
			log_msg("切入 StateMissionStart 失败: " .. tostring(err_c), "ERROR")
			cleanup_replay_state(false)
		end
	end

	-- -------------------------------------------------------------------------
	-- 快捷键输入、命令文件轮询（netplay-cmd.txt）与游戏内可交互进度条（BarUI）
	-- -------------------------------------------------------------------------
	local function resolve_key_idx(candidates)
		local kb = rawget(_G, "Keyboard")
		if not kb or not kb.button_index then return nil end
		for i = 1, #candidates do
			local ok, idx = pcall(kb.button_index, candidates[i])
			if ok and raw_type(idx) == "number" and idx >= 0 then
				return idx
			end
		end
		return nil
	end

	local function ensure_keys_resolved()
		if R.keys then return R.keys end
		-- 【源码】lua__utility__input_utility.lua:110-140, 420
		local function np(d)
			return resolve_key_idx({ "numpad " .. d, "num " .. d, "numpad_" .. d, "kp_" .. d })
		end
		local chat_cands = {}
		local save_mgr = rawget(_G, "SaveManager")
		if raw_type(save_mgr) == "table" and raw_type(save_mgr.get) == "function" then
			local ok_ck, ck = pcall(save_mgr.get, save_mgr, "chat_key")
			if ok_ck and raw_type(ck) == "string" and ck ~= "" then
				chat_cands[#chat_cands + 1] = ck
			end
		end
		chat_cands[#chat_cands + 1] = "enter"
		chat_cands[#chat_cands + 1] = "return"
		R.keys = {
			space = resolve_key_idx({ "space" }),
			left = resolve_key_idx({ "left" }),
			right = resolve_key_idx({ "right" }),
			up = resolve_key_idx({ "up" }),
			down = resolve_key_idx({ "down" }),
			esc = resolve_key_idx({ "esc", "escape" }),
			pause = np("5"),
			back_10 = np("4"),
			fwd_10 = np("6"),
			back_60 = np("1"),
			fwd_60 = np("3"),
			slower = np("7"),
			faster = np("9"),
			cam_next = np("0"),
			cam_alt = np("8"),
			cam_toggle = resolve_key_idx({ "v" }),
			-- 2026-11-28 跟分屏阵亡观战一样：W/A 上一位，S/D 下一位
			cam_w = resolve_key_idx({ "w" }),
			cam_a = resolve_key_idx({ "a" }),
			cam_s = resolve_key_idx({ "s" }),
			cam_d = resolve_key_idx({ "d" }),
			tab = resolve_key_idx({ "tab" }),
			light = resolve_key_idx({ "l" }),
			chat = resolve_key_idx(chat_cands),
		}
		log_msg(sformat(
			"快捷键索引解析完成: space=%s left=%s right=%s up=%s down=%s esc=%s tab=%s l=%s v=%s chat=%s | num5=%s num4=%s num6=%s num1=%s num3=%s num7=%s num9=%s num0=%s num8=%s",
			tostring(R.keys.space), tostring(R.keys.left), tostring(R.keys.right),
			tostring(R.keys.up), tostring(R.keys.down), tostring(R.keys.esc),
			tostring(R.keys.tab), tostring(R.keys.light), tostring(R.keys.cam_toggle), tostring(R.keys.chat),
			tostring(R.keys.pause), tostring(R.keys.back_10), tostring(R.keys.fwd_10),
			tostring(R.keys.back_60), tostring(R.keys.fwd_60),
			tostring(R.keys.slower), tostring(R.keys.faster),
			tostring(R.keys.cam_next), tostring(R.keys.cam_alt)
		), "INFO")
		return R.keys
	end

	local function key_pressed(idx)
		if not idx then return false end
		local kb = rawget(_G, "Keyboard")
		if not kb or not kb.pressed then return false end
		local ok, v = pcall(kb.pressed, idx)
		return ok and (v == true or (raw_type(v) == "number" and v > 0))
	end

	local BarUI = {}
	-- 和原版 HUD 一致：字体沿用已验证支持中文的 body_large（【源码】lua__hud__hud.lua:198），字号压低至 BAR_FONT_SIZE=17 适配底栏，文字灰白 200（hud.lua:1697）
	BarUI.FONT = "body_large"
	BarUI.FONT_SIZE = CFG.BAR_FONT_SIZE
	-- 原版 HUD 面板：basicbox_01 九宫格贴图，白色 150 透明度着色（【源码】lua__hud__hud.lua:831, 888-900）
	BarUI.PANEL_ALPHA = 150
	local function hud_text_color(a) return Color(a or 255, 200, 200, 200) end
	local function hud_panel_color(a) return Color(a or BarUI.PANEL_ALPHA, 255, 255, 255) end

	-- 只记一次的诊断（进度条没画出来时用来判断卡在哪一步）
	local function bar_diag_once(key, msg)
		R.bar_diag = R.bar_diag or {}
		if R.bar_diag[key] then return end
		R.bar_diag[key] = true
		log_msg("进度条诊断: " .. msg, "INFO")
	end

	local function format_mmss(ms)
		local total_s = floor(mmax(0, ms or 0) / 1000)
		local m = floor(total_s / 60)
		local s = total_s % 60
		return sformat("%02d:%02d", m, s)
	end

	local function make_color(rgba, alpha_override)
		return Color(alpha_override or rgba[1], rgba[2], rgba[3], rgba[4])
	end

	function BarUI.trigger_play_icon()
		local ui = R.ui
		ui.play_icon_lit = true
		ui.last_mouse_move = os.clock()
	end

	function BarUI.show_toast(text, seconds)
		local ui = R.ui
		if raw_type(text) ~= "string" or text == "" then
			ui.toast_text = nil
			ui.toast_until = 0
			return
		end
		ui.toast_text = text
		ui.toast_until = os.clock() + ((raw_type(seconds) == "number" and seconds > 0) and seconds or CFG.ESC_EXIT_CONFIRM_SEC)
	end

	function BarUI.request_seek(ms)
		R.ui.pending_seek_ms = ms
		BarUI.trigger_play_icon()
	end

	function BarUI.on_enter_game()
		local ui = R.ui
		ui.has_mouse = false
		ui.prev_left_down = false
		-- 进局默认鼠标未动即收成细黄条，晃动鼠标立即展开（【用户 2026-11-28】）
		local now = os.clock()
		ui.last_mouse_move = now - CFG.BAR_HIDE_DELAY - 1
		ui.esc_confirm_until = 0
		ui.toast_text = nil
		ui.toast_until = 0
		ui.play_icon_lit = false
		ui.play_icon_alpha = 0
		ui.play_icon_last_t = now
		ui.prev_ended = false
		ui.dragging = false
		ui.bar_visible = false
		ui.cursor_shown = false
		ui.drawn_frame = -1
		R.frame_no = R.frame_no or 0
		R.bar_diag = nil
	end

	-- 同步原版 CursorManager（【源码】lua__managers__cursor_manager.lua / lua__states__state_game.lua:186-188, 1787-1789）
	function BarUI.sync_cursor(want_show)
		local ui = R.ui
		local cm = rawget(_G, "CursorManager")
		if raw_type(cm) ~= "table" then
			ui.cursor_shown = want_show
			return false
		end
		if want_show then
			if cm.set_cursor then pcall(cm.set_cursor, cm, "hud/cursors/menu") end
			if cm.set_show_cursor then pcall(cm.set_show_cursor, cm, true) end
			if cm.set_clip_cursor then pcall(cm.set_clip_cursor, cm, false) end
			if not ui.cursor_shown then
				bar_diag_once("cursor_show", "叫原版显示鼠标指针 shown=" .. tostring(rawget(cm, "shown")))
			end
			ui.cursor_shown = true
		elseif ui.cursor_shown then
			if cm.set_show_cursor then pcall(cm.set_show_cursor, cm, false) end
			if cm.set_clip_cursor then pcall(cm.set_clip_cursor, cm, false) end
			ui.cursor_shown = false
		end
		return true
	end

	function BarUI.detect_locale_only()
		local ui = R.ui
		if ui.lang_checked then return end
		ui.lang_checked = true
		-- 复用 hellbox_room_filter.lua:44-56 方案：按当前游戏语言决定中文/英文，防英文字库缺汉字变方块
		local lm = rawget(_G, "LocalizationManager")
		if raw_type(lm) == "table" and raw_type(lm.string) == "function" then
			local ok, sample = pcall(lm.string, lm, "filter_hide_full_games")
			if ok and raw_type(sample) == "string" and sfind(sample, "[\228-\233]") then
				ui.is_chinese = true
			end
		end
	end

	function BarUI.detect_locale_and_glyphs(gui)
		local ui = R.ui
		BarUI.detect_locale_only()
		if ui.glyph_checked then return end
		-- 检测字体是否支持全角乘号 "×"，不支持自动回退 "x"
		if gui and gui.get_text_extents then
			ui.glyph_checked = true
			local ok_e, w = pcall(function()
				gui:set_current_font(BarUI.FONT)
				gui:set_ignore_size_scale(false)
				local rw = gui:get_text_extents("\195\151", nil, BarUI.FONT_SIZE)
				return rw
			end)
			if ok_e and raw_type(w) == "number" and w > 0.5 then
				ui.mul_glyph = "\195\151"
			else
				ui.mul_glyph = "x"
			end
		end
	end

	function BarUI.measure_text(gui, str)
		if not gui or not gui.get_text_extents or not str then
			return (#tostring(str or "")) * 7, 14
		end
		local ok, w, h = pcall(function()
			gui:set_ignore_size_scale(false)
			gui:set_current_font(BarUI.FONT)
			-- HdGui:get_text_extents 在 ignore_size_scale=false 且第 4 参未置 true 时已按 ui_scale 缩放并返回屏幕像素（【源码】lua__gui__hd_gui.lua:387,482-488）
			local rw, rh = gui:get_text_extents(str, nil, BarUI.FONT_SIZE)
			local sc = (raw_type(gui.ui_scale) == "number" and gui.ui_scale > 0) and gui.ui_scale or 1
			return rw or 0, (raw_type(rh) == "number" and rh > 0) and rh or (BarUI.FONT_SIZE * sc)
		end)
		if ok and raw_type(w) == "number" and w > 0 then
			return w, (raw_type(h) == "number" and h > 0) and h or 15
		end
		return (#str) * 8, 15
	end

	function BarUI.draw_text_px(gui, str, x, y, z, color, shadow_alpha)
		gui:set_ignore_position_scale(true)
		gui:set_ignore_size_scale(false)
		gui:set_current_font(BarUI.FONT)
		local fsz = BarUI.FONT_SIZE
		if shadow_alpha and shadow_alpha > 0 then
			gui:text(str, Vector3(x + 1, y - 1, z - 0.1), Color(shadow_alpha, 0, 0, 0), nil, fsz)
		end
		gui:text(str, Vector3(x, y, z), color, nil, fsz)
	end

	function BarUI.draw_rect_px(gui, x, y, w, h, z, color)
		if w <= 0 or h <= 0 then return end
		gui:set_ignore_position_scale(true)
		gui:set_ignore_size_scale(true)
		gui:rect(Vector3(x, y, z), Vector2(w, h), color)
	end

	-- 按原版 Hud.draw_panel 的九宫格画法画面板（像素坐标版，【源码】lua__hud__hud.lua:888-900）
	function BarUI.draw_panel_px(gui, x, y, w, h, z, col)
		if w <= 0 or h <= 0 then return end
		gui:set_ignore_position_scale(true)
		gui:set_ignore_size_scale(true)
		local u2, v3 = 2 / 16, 1 / 256
		gui:image("basicbox_01", Vector3(x - 2, y - 1, z), Vector2(2, h + 1), col, Vector2(0, v3), Vector2(u2, 1 - v3))
		gui:image("basicbox_01", Vector3(x - 2, y + h, z), Vector2(w + 4, 1), col, Vector2(u2, 1 - v3), Vector2(1 - u2, 1))
		gui:image("basicbox_01", Vector3(x + w, y - 1, z), Vector2(2, h + 1), col, Vector2(1 - u2, v3), Vector2(1, 1 - v3))
		gui:image("basicbox_01", Vector3(x - 2, y - 1, z), Vector2(w + 4, 1), col, Vector2(u2, 0), Vector2(1 - u2, v3))
		gui:image("basicbox_01", Vector3(x, y, z), Vector2(w, h), col, Vector2(u2 * 2, v3 * 2), Vector2(1 - u2 * 2, 1 - v3 * 2))
	end

	-- 所有框一律画成原版 HUD 面板；panel_col 只控制面板深浅（白色着色的透明度）
	function BarUI.draw_box_bordered(gui, x, y, w, h, z, panel_col)
		BarUI.draw_panel_px(gui, x, y, w, h, z, panel_col or hud_panel_color())
	end

	-- 纯 rect 绘播放三角形（不依赖字体图标）
	function BarUI.draw_play_icon(gui, cx, cy, size, z, col)
		local half = floor(size * 0.5)
		local cols = mmax(5, floor(size * 0.85))
		local x0 = floor(cx - cols * 0.42)
		for i = 0, cols - 1 do
			local frac = 1.0 - (i / mmax(1, cols - 1))
			local ch = mmax(2, floor(half * 2 * frac))
			BarUI.draw_rect_px(gui, x0 + i, floor(cy - ch * 0.5), 1, ch, z, col)
		end
	end

	-- 纯 rect 绘暂停双竖杠
	function BarUI.draw_pause_icon(gui, cx, cy, size, z, col)
		local bw = mmax(3, floor(size * 0.26))
		local gap = mmax(3, floor(size * 0.24))
		local bh = mmax(8, floor(size * 0.92))
		local y0 = floor(cy - bh * 0.5)
		BarUI.draw_rect_px(gui, floor(cx - gap * 0.5 - bw), y0, bw, bh, z, col)
		BarUI.draw_rect_px(gui, floor(cx + gap * 0.5), y0, bw, bh, z, col)
	end

	-- 纯 rect 绘关键时刻小倒三角（尖朝下指向波形）
	function BarUI.draw_marker_triangle(gui, cx, tip_y, height, z, col, highlight)
		local h = mmax(4, floor(height))
		if highlight then
			for r = 0, h do
				local w = r * 2 + 3
				BarUI.draw_rect_px(gui, floor(cx - w * 0.5), tip_y + r - 1, w, 1, z - 0.1, Color(230, 255, 255, 255))
			end
		end
		for r = 0, h - 1 do
			local w = r * 2 + 1
			BarUI.draw_rect_px(gui, floor(cx - w * 0.5), tip_y + r, w, 1, z, col)
		end
	end

	function BarUI.resolve_objective_name(marker)
		if not marker then return nil end
		local prefer_plural = (raw_type(marker.group_total) == "number" and marker.group_total > 1)
		local entry = marker.level_id and R.objective_names[marker.level_id]
		local key = nil
		if raw_type(entry) == "table" then
			key = prefer_plural and (entry.plural or entry.single) or (entry.single or entry.plural)
		elseif raw_type(entry) == "string" then
			key = entry
		end
		if not key and marker.go_id and R.state_game and R.state_game.entity_storage then
			local u = R.state_game.entity_storage:unit(marker.go_id)
			local lsm = rawget(_G, "LuaSettingsManager")
			if u and Unit.alive(u) and lsm and lsm.get_settings_by_unit then
				local ok, stg = pcall(lsm.get_settings_by_unit, lsm, u)
				if ok and raw_type(stg) == "table" and raw_type(stg.objective_info) == "table" then
					local oi = stg.objective_info
					key = prefer_plural and (oi.display_name_plural or oi.display_name_single) or (oi.display_name_single or oi.display_name_plural)
					if marker.level_id and (oi.display_name_single or oi.display_name_plural) then
						R.objective_names[marker.level_id] = { single = oi.display_name_single, plural = oi.display_name_plural }
					end
				end
			end
		end
		if raw_type(key) == "string" and key ~= "" then
			local lm = rawget(_G, "LocalizationManager")
			if raw_type(lm) == "table" and raw_type(lm.string) == "function" then
				local ok_t, txt = pcall(lm.string, lm, key)
				if ok_t and raw_type(txt) == "string" and txt ~= "" and ssub(txt, 1, 4) ~= "LOC:" then
					return txt
				end
			end
		end
		return nil
	end

	function BarUI.format_marker_tooltip(marker)
		local cn = R.ui.is_chinese
		local ts = format_mmss(marker.t_ms)
		local k = marker.kind
		if k == "death" then
			local base = cn and "潜兵阵亡" or "Helldiver KIA"
			if raw_type(marker.detail) == "string" and marker.detail ~= "" then
				return ts .. " " .. base .. (cn and "：" or ": ") .. marker.detail
			end
			return ts .. " " .. base
		elseif k == "objective" then
			local base = cn and "任务完成" or "Objective Complete"
			local name = BarUI.resolve_objective_name(marker)
			if name then
				return ts .. " " .. base .. (cn and "：" or ": ") .. name
			end
			return ts .. " " .. base
		elseif k == "reinforce" then
			return ts .. " " .. (cn and "呼叫增援" or "Reinforce Called")
		elseif k == "extract" then
			return ts .. " " .. (cn and "开始撤离" or "Extraction Started")
		end
		return ts .. " " .. tostring(k)
	end

	function BarUI.marker_color(kind)
		if kind == "death" then return CFG.COLOR_MARK_DEATH end
		if kind == "objective" then return CFG.COLOR_MARK_OBJECTIVE end
		if kind == "reinforce" then return CFG.COLOR_MARK_REINFORCE end
		return CFG.COLOR_MARK_EXTRACT
	end

	function BarUI.read_mouse(gui)
		local m = rawget(_G, "Mouse")
		if not m or not m.axis or not m.axis_index then
			return nil, nil, false
		end
		local ok_p, mx, my = pcall(function()
			local idx = m.axis_index("cursor")
			if not idx then return nil, nil end
			local v = m.axis(idx)
			if not v then return nil, nil end
			local x, y = Vector3.to_elements(v)
			return x, y
		end)
		local left_down = false
		if m.button_index and m.button then
			local ok_b, bval = pcall(function()
				local bi = m.button_index("left")
				if not bi then return 0 end
				return m.button(bi)
			end)
			if ok_b and raw_type(bval) == "number" and bval > 0.5 then
				left_down = true
			end
		end
		if ok_p and raw_type(mx) == "number" and raw_type(my) == "number" then
			-- 鼠标坐标是整个窗口的，画面（视口）在窗口里可能有偏移；原版菜单读鼠标后先减掉视口偏移
			-- 【源码】lua__menu__menu_screen_base.lua:1087-1097（viewport:window() 第 3、4 个返回值）
			local vp = gui and gui.viewport_proxy
			if vp and vp.window then
				local ok_w, vw, vh, ox, oy = pcall(vp.window, vp)
				if ok_w then
					if not R.logged_vp_offset then
						R.logged_vp_offset = true
						log_msg(sformat("进度条诊断: 视口 %sx%s 偏移 x=%s y=%s 鼠标原始=%.0f,%.0f",
							tostring(vw), tostring(vh), tostring(ox), tostring(oy), mx, my), "INFO")
					end
					if raw_type(ox) == "number" then mx = mx - ox end
					if raw_type(oy) == "number" then my = my - oy end
				end
			end
			return mx, my, left_down
		end
		return nil, nil, left_down
	end

	function BarUI.point_in_rect(px, py, x, y, w, h)
		return px >= x and px <= (x + w) and py >= y and py <= (y + h)
	end

	function BarUI.format_speed_label(speed, mul_glyph)
		local sp = speed or 1
		local s
		if abs(sp - floor(sp + 0.5)) < 0.01 then
			s = tostring(floor(sp + 0.5))
		elseif abs(sp * 2 - floor(sp * 2 + 0.5)) < 0.01 then
			s = sformat("%.1f", sp)
		else
			s = sformat("%.2f", sp)
		end
		return s .. (mul_glyph or "x")
	end

	function BarUI.cycle_speed(p)
		local steps = CFG.SPEED_STEPS
		local next_idx = (p.speed_idx % #steps) + 1
		p.speed_idx = next_idx
		p.speed = steps[next_idx]
		log_msg(sformat("进度条切换倍速 -> %.2fx", p.speed), "INFO")
	end

	function BarUI.toggle_pause(p)
		if p.ended then
			p:seek(0)
			p.paused = false
		else
			p.paused = not p.paused
		end
		-- 按暂停 / 继续时点亮画面中间大图标并展开进度条，鼠标停住 BAR_HIDE_DELAY 秒后一起收起
		BarUI.trigger_play_icon()
		log_msg(p.paused and "回放已暂停" or "回放继续播放", "INFO")
	end

	-- 开灯切换（仅改主视口配色：day / 进关原配色，不动灯光单位与手电筒；全部 pcall 防闪退）
	-- 【源码】lua__tutorial__tutorial_stage_state_machine.lua:228 / lua__utility__generated_level.lua:2021
	function BarUI.toggle_light()
		local sg = R.state_game
		local vp = sg and sg.viewport
		if not vp or raw_type(vp.set_shading_environment_settings) ~= "function" then
			if not R.logged_light_err then
				R.logged_light_err = true
				log_msg("回放开灯切换跳过：缺少 viewport:set_shading_environment_settings", "WARN")
			end
			return
		end
		BarUI.detect_locale_only()
		local cn = R.ui.is_chinese
		if not R.light_on then
			local ok, err = pcall(vp.set_shading_environment_settings, vp, CFG.LIGHT_ENV_NAME, CFG.LIGHT_BLEND_WEIGHT)
			if ok then
				R.light_on = true
				BarUI.show_toast(cn and "已开灯（L 切换）" or "Lights ON (L to toggle)", CFG.TOAST_TOGGLE_SEC)
				log_msg("回放开灯: shading_environment_setting -> " .. CFG.LIGHT_ENV_NAME, "INFO")
			elseif not R.logged_light_err then
				R.logged_light_err = true
				log_msg("回放开灯失败: " .. tostring(err), "WARN")
			end
		else
			local orig_env = sg.generated_level and sg.generated_level.shading_environment_setting
			if raw_type(orig_env) ~= "string" or orig_env == "" then
				if not R.logged_light_err then
					R.logged_light_err = true
					log_msg("回放恢复原画面跳过：取不到 generated_level.shading_environment_setting", "WARN")
				end
				return
			end
			local ok, err = pcall(vp.set_shading_environment_settings, vp, orig_env, CFG.LIGHT_BLEND_WEIGHT)
			if ok then
				R.light_on = false
				BarUI.show_toast(cn and "已恢复原画面（L 切换）" or "Original lighting (L to toggle)", CFG.TOAST_TOGGLE_SEC)
				log_msg("回放恢复原画面: shading_environment_setting -> " .. orig_env, "INFO")
			elseif not R.logged_light_err then
				R.logged_light_err = true
				log_msg("回放恢复原画面失败(" .. tostring(orig_env) .. "): " .. tostring(err), "WARN")
			end
		end
	end

	-- 统一切换回放视角（0 = 公共视角；1..13 = 跟随指定槽位），同步 Toast、上次跟随槽位与日志
	function BarUI.set_cam_mode(target_mode, source_tag)
		BarUI.detect_locale_only()
		local cn = R.ui.is_chinese
		local mode = (raw_type(target_mode) == "number" and target_mode >= 1 and target_mode <= CFG.MP8_MAX_PLAYERS)
			and floor(target_mode) or 0
		R.cam_mode = mode
		if mode >= 1 then
			R.cam_last_follow_slot = mode
		end
		R.cam_follow_av = nil
		R.cam_snap_pending = true
		R.shared_cam_submode = nil
		update_cam_label()
		if mode == 0 then
			BarUI.show_toast(cn and "视角: 公共视角（V 切换跟随）" or "Camera: Shared (V to follow)", 1.8)
		else
			local has_av = (find_player_camera_unit_by_slot(mode) ~= nil)
			if has_av then
				BarUI.show_toast((cn and "跟随视角: " or "Follow: ") .. R.cam_label, 1.8)
			else
				BarUI.show_toast(
					(cn and "跟随视角: " or "Follow: ") .. R.cam_label .. (cn and "（当前阵亡/待命）" or " (dead/waiting)"),
					2.2
				)
			end
		end
		log_msg("回放视角切换(" .. tostring(source_tag or "user") .. ") -> " .. R.cam_label .. " (mode=" .. tostring(mode) .. ")", "INFO")
	end

	-- 一键在「公共视角 ↔ 跟随视角」之间切换（公共→跟随恢复上次跟随槽位或录像拥有者/1号位）
	function BarUI.toggle_cam_mode(source_tag)
		if R.cam_mode == 0 then
			local slots = CoreUtil.collect_cam_slots(R.nrec and R.nrec.roster, R.state_game and R.state_game.players)
			local pick = R.cam_last_follow_slot
			local valid = false
			if raw_type(pick) == "number" and pick >= 1 then
				for i = 1, #slots do
					if slots[i] == pick then valid = true break end
				end
			end
			if not valid then
				pick = R.default_cam_slot
				if raw_type(pick) == "number" and pick >= 1 then
					for i = 1, #slots do
						if slots[i] == pick then valid = true break end
					end
				end
			end
			if not valid then
				pick = slots[1] or 1
			end
			BarUI.set_cam_mode(pick, source_tag or "toggle")
		else
			R.cam_last_follow_slot = R.cam_mode
			BarUI.set_cam_mode(0, source_tag or "toggle")
		end
	end

	-- 画面中央半透明播放/暂停大图标（表示当前状态：暂停中/播完停住画暂停双竖杠，播放中画播放三角）
	function BarUI.draw_center_play_icon(gui, sw, sh, bs, layer, p, alpha)
		if raw_type(alpha) ~= "number" or alpha <= 0 then return end
		local panel_a = floor(CFG.PLAY_ICON_PANEL_ALPHA * alpha + 0.5)
		local icon_a = floor(CFG.PLAY_ICON_ALPHA * alpha + 0.5)
		if panel_a <= 0 and icon_a <= 0 then return end
		local cx = floor(sw * 0.5)
		local cy = floor(sh * 0.5)
		local box_sz = floor(CFG.PLAY_ICON_BOX_DESIGN * bs + 0.5)
		local bx = floor(cx - box_sz * 0.5)
		local by = floor(cy - box_sz * 0.5)
		local z_base = layer + CFG.PLAY_ICON_LAYER_OFFSET
		if panel_a > 0 then
			BarUI.draw_box_bordered(gui, bx, by, box_sz, box_sz, z_base, hud_panel_color(panel_a))
		end
		if icon_a > 0 then
			local icon_sz = floor(CFG.PLAY_ICON_SIZE_DESIGN * bs + 0.5)
			local col = make_color(CFG.COLOR_YELLOW, icon_a)
			if p.paused or p.ended then
				BarUI.draw_pause_icon(gui, cx, cy, icon_sz, z_base + 1, col)
			else
				BarUI.draw_play_icon(gui, cx, cy, icon_sz, z_base + 1, col)
			end
		end
	end

	-- 通用屏幕小提示（水平居中，展开与收起态均固定在同一安全高度）
	function BarUI.draw_toast(gui, sw, sh, lay, layer, now)
		local ui = R.ui
		local txt = ui.toast_text
		if not txt or txt == "" then return end
		if now >= (ui.toast_until or 0) then
			ui.toast_text = nil
			ui.toast_until = 0
			return
		end
		local bs = lay.bs
		local tw, th = BarUI.measure_text(gui, txt)
		local pad_x = floor(CFG.TOAST_PAD_X_DESIGN * bs + 0.5)
		local pad_y = floor(CFG.TOAST_PAD_Y_DESIGN * bs + 0.5)
		local box_w = floor(tw + pad_x * 2)
		local box_h = floor(th + pad_y * 2)
		local box_x = floor((sw - box_w) * 0.5)
		local box_y = compute_toast_y(sw, sh, lay, R.hud_hidden == true, R.has_8p_slots == true)
		local z_base = layer + CFG.TOAST_LAYER_OFFSET
		BarUI.draw_box_bordered(gui, box_x, box_y, box_w, box_h, z_base, hud_panel_color(CFG.TOAST_PANEL_ALPHA))
		BarUI.draw_text_px(
			gui, txt,
			floor(box_x + pad_x), floor(box_y + box_h * 0.5 - th * 0.34),
			z_base + 0.5, hud_text_color(), nil
		)
	end

	-- 推进分帧强度扫描并同步关卡首次变化时间表到 ReplayPlayer
	function BarUI.tick_scanner(budget_sec)
		local sc = R.scanner
		if not sc then return end
		if not sc.done then
			local ok, done = pcall(sc.step, sc, budget_sec)
			if not ok then
				log_msg("强度扫描异常，关闭扫描器: " .. tostring(done), "WARN")
				pcall(sc.close, sc)
				R.scanner = nil
				return
			end
		end
		if sc.done and not R.scanner_applied then
			R.scanner_applied = true
			if R.player and R.player.set_level_first_changes then
				R.player:set_level_first_changes(sc.level_first_change_ms)
			end
			local lvl_cnt = 0
			for _ in pairs(sc.level_first_change_ms) do lvl_cnt = lvl_cnt + 1 end
			log_msg(sformat(
				"强度扫描完成: 用时=%.1fms 记录=%d 秒数=%d 杀怪=%d 战备=%d 开火=%d 峰值=%.1f@%ds 标记=%d 聊天=%d 单向关卡物件=%d",
				sc.elapsed_ms, sc.records_scanned, sc.num_secs,
				sc.total_kills, sc.total_stratagems, sc.total_fires,
				sc.max_intensity, sc.peak_sec, #sc.markers, #(sc.chat_msgs or {}), lvl_cnt
			), "INFO")
		end
	end

	function BarUI.update_and_draw(hud_inst, src)
		local p = R.player
		if not p then bar_diag_once("no_player", "R.player 为空，跳过（来源=" .. tostring(src) .. "）") return end
		if not hud_inst then bar_diag_once("no_hud", "没有 Hud 实例（来源=" .. tostring(src) .. "）") return end
		-- 同一帧只画一次（Hud.update 和 StateGame.update 两条路都会调到）
		if R.ui.drawn_frame == R.frame_no then return end
		local gui = hud_inst.hd_gui
		if not gui or not gui.rect or not gui.text then
			bar_diag_once("no_gui", "Hud 没有 hd_gui（来源=" .. tostring(src) .. "）")
			return
		end
		R.ui.drawn_frame = R.frame_no
		if not R.bar_diag or not R.bar_diag["first_" .. tostring(src)] then
			local sr = gui.screen_resolution
			bar_diag_once("first_" .. tostring(src), sformat("首次绘制 来源=%s 分辨率=%sx%s 缩放=%s",
				tostring(src), tostring(sr and sr.width), tostring(sr and sr.height), tostring(gui.ui_scale)))
		end

		-- 每帧分帧推进扫描器（已扫完则 0 开销）
		BarUI.tick_scanner(CFG.SCAN_FRAME_BUDGET_SEC)

		BarUI.detect_locale_and_glyphs(gui)

		local ui = R.ui
		local now = os.clock()
		local sw = (gui.screen_resolution and gui.screen_resolution.width) or CFG.BAR_DESIGN_W
		local sh = (gui.screen_resolution and gui.screen_resolution.height) or CFG.BAR_DESIGN_H
		local lay = compute_bar_layout(sw, sh)
		local bs = lay.bs

		local mx, my, left_down = BarUI.read_mouse(gui)
		local has_mouse = (mx ~= nil and my ~= nil)
		local just_pressed = left_down and not ui.prev_left_down
		local just_released = (not left_down) and ui.prev_left_down
		ui.prev_left_down = left_down

		-- 直接从 Hud 实例的 hud_info + players 实时计算每个在场玩家状态栏的屏幕像素矩形（不依赖 draw_hud_background 钩子）
		if not R.hud_hidden then
			R.hud_panel_rects = CoreUtil.compute_hud_panel_rects(hud_inst, gui, R.state_game and R.state_game.players)
			if not R.bar_diag or not R.bar_diag.hud_rects_ready then
				local cnt, sample = 0, nil
				for slot, rect in pairs(R.hud_panel_rects) do
					cnt = cnt + 1
					if not sample or slot < sample.slot then sample = rect end
				end
				if cnt > 0 and sample then
					bar_diag_once("hud_rects_ready", sformat(
						"玩家 HUD 点击区就绪: %d 个面板，示例 P%d=(%.0f,%.0f %.0fx%.0f)",
						cnt, sample.slot, sample.x, sample.y, sample.w, sample.h
					))
				end
			end
		else
			R.hud_panel_rects = {}
		end

		-- 回放点击角色 HUD 面板切换跟随视角（仅避开当前实际可见的进度条区域，且未隐藏 HUD、未拖动进度条时生效）
		local hovered_hud = nil
		if has_mouse and not R.hud_hidden and not ui.dragging then
			local on_bar
			if ui.bar_visible then
				on_bar = BarUI.point_in_rect(mx, my, lay.bar_x, lay.bar_y, lay.bar_w, lay.bar_h)
			else
				on_bar = BarUI.point_in_rect(mx, my, lay.slim_x, lay.slim_y, lay.slim_w, lay.slim_h)
			end
			if not on_bar then
				for _, rect in pairs(R.hud_panel_rects) do
					if BarUI.point_in_rect(mx, my, rect.x, rect.y, rect.w, rect.h) then
						hovered_hud = rect
						break
					end
				end
			end
		end
		if hovered_hud then
			ui.last_mouse_move = now
			if just_pressed then
				local target_slot = hovered_hud.slot
				if target_slot and target_slot >= 1 and target_slot <= CFG.MP8_MAX_PLAYERS then
					BarUI.set_cam_mode(target_slot, "点击HUD")
				end
			end
		end

		-- 播到结尾自动停住的那一帧：点亮画面中央大图标并展开进度条
		local is_ended = (p.ended == true)
		if is_ended and not ui.prev_ended then
			BarUI.trigger_play_icon()
		end
		ui.prev_ended = is_ended

		-- 判定展开 / 收起状态（不动鼠标 2s 收成细黄条；悬停在条上、拖动中时不收；暂停行为同播放）
		local want_visible = eval_bar_visibility(ui, now, mx, my, has_mouse, lay, just_pressed)

		-- 中央播放/暂停大图标线性淡入淡出：
		--   - 进度条收起时一起消失并清除点亮标记（下次单纯晃鼠标不亮）
		--   - 进度条展开时，已点亮或处于暂停/播完停住态时显示
		local want_icon = false
		if not want_visible then
			ui.play_icon_lit = false
		elseif ui.play_icon_lit or p.paused or p.ended then
			want_icon = true
		end
		local dt_icon = now - (ui.play_icon_last_t or now)
		if dt_icon < 0 then dt_icon = 0 elseif dt_icon > 0.2 then dt_icon = 0.2 end
		ui.play_icon_last_t = now
		local fade_step = dt_icon / CFG.PLAY_ICON_FADE_SEC
		if want_icon then
			ui.play_icon_alpha = mmin(1, (ui.play_icon_alpha or 0) + fade_step)
		else
			ui.play_icon_alpha = mmax(0, (ui.play_icon_alpha or 0) - fade_step)
		end

		local has_engine_cursor = BarUI.sync_cursor(want_visible)

		local ok_draw, err_draw = pcall(function()
			local dur = mmax(1, p.duration_ms or 0)
			local cur_ms = mmin(dur, mmax(0, p.time_ms or 0))
			local cur_frac = cur_ms / dur
			local layer = CFG.HUD_LAYER

			gui:move(Vector3.zero())

			-- =================================================================
			-- 状态 A：收起态（鼠标不动 -> 4px 细黄条 + 右侧紧凑时间，位于屏幕最下方空隙）
			-- =================================================================
			if not want_visible then
				if not R.hud_hidden then
					local slim_w = lay.slim_w
					local slim_x = lay.slim_x
					local slim_y = lay.slim_y
					local slim_h = lay.slim_h
					BarUI.draw_rect_px(gui, slim_x, slim_y, slim_w, slim_h, layer, Color(130, 0, 0, 0))
					local played_w = floor(slim_w * cur_frac + 0.5)
					if played_w > 0 then
						BarUI.draw_rect_px(gui, slim_x, slim_y, played_w, slim_h, layer + 0.5, make_color(CFG.COLOR_YELLOW))
					end
					if played_w < slim_w then
						BarUI.draw_rect_px(gui, slim_x + played_w, slim_y, slim_w - played_w, slim_h, layer + 0.4, Color(95, 220, 220, 220))
					end
					local t_str = format_mmss(cur_ms) .. " / " .. format_mmss(dur)
					local tw, th = BarUI.measure_text(gui, t_str)
					local tx = mmin(sw - tw - floor(12 * bs), slim_x + slim_w + floor(10 * bs))
					local ty = mmax(4, floor(slim_y + slim_h * 0.5 - th * 0.35))
					BarUI.draw_text_px(gui, t_str, tx, ty, layer + 1, hud_text_color(), 180)
				end
			else
				-- =================================================================
				-- 状态 B：展开态（固定在屏幕最下方状态栏下面，按屏幕尺寸定位，不依赖 HUD 面板）
				-- =================================================================
			local bar_w = lay.bar_w
			local bar_h = lay.bar_h
			local bar_x = lay.bar_x
			local bar_y = lay.bar_y

			local pad_x = floor(10 * bs)
			local btn_h = mmax(22, floor(26 * bs))
			local btn_y = bar_y + floor((bar_h - btn_h) * 0.5)

			-- 左侧：播放/暂停按钮 + 时间
			local play_x = bar_x + pad_x
			local play_w = btn_h
			local time_str = format_mmss(cur_ms) .. " / " .. format_mmss(dur)
			local time_sample_w, time_h = BarUI.measure_text(gui, "00:00 / 00:00")
			local time_w = mmax(floor(86 * bs), floor(time_sample_w + 6))
			local time_x = play_x + play_w + floor(8 * bs)

			-- 右侧：退出按钮 + 倍速按钮 + 开灯按钮
			local exit_label = ui.is_chinese and "退出回放" or "EXIT"
			local exit_tw, exit_th = BarUI.measure_text(gui, exit_label)
			local exit_w = mmax(floor(62 * bs), floor(exit_tw + 14 * bs))
			local exit_x = bar_x + bar_w - pad_x - exit_w

			local spd_label = BarUI.format_speed_label(p.speed, ui.mul_glyph)
			local spd_tw, spd_th = BarUI.measure_text(gui, "0.25" .. ui.mul_glyph)
			local spd_w = mmax(floor(40 * bs), floor(spd_tw + 12 * bs))
			local spd_x = exit_x - floor(6 * bs) - spd_w

			local light_label
			if ui.is_chinese then
				light_label = R.light_on and "关灯" or "开灯"
			else
				light_label = R.light_on and "Dark" or "Light"
			end
			local light_sample_w, light_th = BarUI.measure_text(gui, ui.is_chinese and "开灯" or "Light")
			local light_w = mmax(floor(40 * bs), floor(light_sample_w + 12 * bs))
			local light_x = spd_x - floor(6 * bs) - light_w

			local function build_cam_btn_label()
				if R.cam_mode == 0 then
					return ui.is_chinese and "公共视角" or "Shared"
				end
				return (ui.is_chinese and "跟随 P" or "Follow P") .. tostring(R.cam_mode)
			end
			local cam_label = build_cam_btn_label()
			local cam_sample_w, cam_th = BarUI.measure_text(gui, ui.is_chinese and "公共视角" or "Follow P13")
			local cam_w = mmax(floor(58 * bs), floor(cam_sample_w + 12 * bs))
			local cam_x = light_x - floor(6 * bs) - cam_w

			-- 中间轨道区（压低波形 + 关键时刻倒三角 + 播放头，全部容纳在 40 设计高内不越界）
			local track_x = time_x + time_w + floor(10 * bs)
			local track_w = mmax(100, cam_x - floor(10 * bs) - track_x)
			local half_wave = mmax(6, floor(bar_h * 0.24))
			local mid_y = bar_y + floor(bar_h * 0.42)
			local mark_tip_y = mid_y + half_wave + mmax(2, floor(2 * bs))
			local mark_h = mmax(4, floor(4.5 * bs))
			local hit_track_y = bar_y + floor(2 * bs)
			local hit_track_h = bar_h - floor(4 * bs)

			-- 悬停命中判定
			local h_play = has_mouse and BarUI.point_in_rect(mx, my, play_x, btn_y, play_w, btn_h)
			local h_cam = has_mouse and BarUI.point_in_rect(mx, my, cam_x, btn_y, cam_w, btn_h)
			local h_light = has_mouse and BarUI.point_in_rect(mx, my, light_x, btn_y, light_w, btn_h)
			local h_spd = has_mouse and BarUI.point_in_rect(mx, my, spd_x, btn_y, spd_w, btn_h)
			local h_exit = has_mouse and BarUI.point_in_rect(mx, my, exit_x, btn_y, exit_w, btn_h)
			local h_track = has_mouse and BarUI.point_in_rect(mx, my, track_x - 4, hit_track_y, track_w + 8, hit_track_h)

			-- 悬停关键时刻标记判定（优先取水平最近且 <= 8*bs 的标记）
			local sc = R.scanner
			local hovered_marker = nil
			local hovered_marker_x = nil
			if has_mouse and h_track and sc and sc.done and #sc.markers > 0 then
				local best_dx = mmax(8, floor(8 * bs))
				for i = 1, #sc.markers do
					local mk = sc.markers[i]
					local mk_x = track_x + floor((mmin(dur, mmax(0, mk.t_ms)) / dur) * track_w + 0.5)
					local dx = abs(mx - mk_x)
					if dx <= best_dx then
						best_dx = dx
						hovered_marker = mk
						hovered_marker_x = mk_x
					end
				end
			end

			-- 处理鼠标点击与拖动（松手才 seek；LIVE_SCRUB=true 时每 0.25s seek）
			local function x_to_ms(px)
				local f = (px - track_x) / mmax(1, track_w)
				if f < 0 then f = 0 elseif f > 1 then f = 1 end
				return floor(f * dur + 0.5)
			end

			if just_pressed and has_mouse and not hovered_hud then
				if h_play then
					BarUI.toggle_pause(p)
				elseif h_cam then
					BarUI.toggle_cam_mode("底栏按钮")
					cam_label = build_cam_btn_label()
				elseif h_light then
					BarUI.toggle_light()
					if ui.is_chinese then
						light_label = R.light_on and "关灯" or "开灯"
					else
						light_label = R.light_on and "Dark" or "Light"
					end
				elseif h_spd then
					BarUI.cycle_speed(p)
				elseif h_exit then
					R.ui.pending_exit = true
					return
				elseif hovered_marker and my >= (mark_tip_y - 3) then
					BarUI.request_seek(hovered_marker.t_ms)
				elseif h_track then
					ui.dragging = true
					ui.drag_ms = x_to_ms(mx)
					ui.last_live_scrub = now
					if CFG.LIVE_SCRUB then
						BarUI.request_seek(ui.drag_ms)
					end
				end
			elseif ui.dragging then
				if has_mouse then
					ui.drag_ms = x_to_ms(mx)
				end
				if left_down then
					if CFG.LIVE_SCRUB and (now - ui.last_live_scrub) >= CFG.LIVE_SCRUB_INTERVAL then
						ui.last_live_scrub = now
						BarUI.request_seek(ui.drag_ms)
					end
				elseif just_released or not left_down then
					ui.dragging = false
					BarUI.request_seek(ui.drag_ms)
					cur_ms = mmin(dur, mmax(0, ui.drag_ms or p.time_ms or 0))
					cur_frac = cur_ms / dur
				end
			end

			-- 1) 主底板（原版 HUD basicbox_01 九宫格面板，无左上角 CAM 文字、不向顶边外侧突出常驻文字）
			local y_col = make_color(CFG.COLOR_YELLOW)
			BarUI.draw_box_bordered(
				gui, bar_x, bar_y, bar_w, bar_h, layer,
				hud_panel_color()
			)

			-- 2) 左侧播放/暂停图形按钮 + 时间文字
			BarUI.draw_box_bordered(
				gui, play_x, btn_y, play_w, btn_h, layer + 1,
				h_play and hud_panel_color(230) or hud_panel_color(90)
			)
			local icon_col = h_play and y_col or hud_text_color()
			local icon_sz = floor(btn_h * 0.52)
			if p.paused or p.ended then
				BarUI.draw_play_icon(gui, play_x + play_w * 0.5, btn_y + btn_h * 0.5, icon_sz, layer + 2, icon_col)
			else
				BarUI.draw_pause_icon(gui, play_x + play_w * 0.5, btn_y + btn_h * 0.5, icon_sz, layer + 2, icon_col)
			end
			BarUI.draw_text_px(
				gui, time_str, time_x, floor(bar_y + bar_h * 0.5 - time_h * 0.34),
				layer + 2, hud_text_color(), nil
			)

			-- 3) 右侧视角按钮 + 开灯按钮 + 倍速按钮 + 退出回放按钮
			BarUI.draw_box_bordered(
				gui, cam_x, btn_y, cam_w, btn_h, layer + 1,
				h_cam and hud_panel_color(230) or hud_panel_color(90)
			)
			local act_cam_w = BarUI.measure_text(gui, cam_label)
			BarUI.draw_text_px(
				gui, cam_label,
				floor(cam_x + (cam_w - act_cam_w) * 0.5),
				floor(btn_y + btn_h * 0.5 - cam_th * 0.34),
				layer + 2, (h_cam or R.cam_mode == 0) and y_col or hud_text_color(), nil
			)

			BarUI.draw_box_bordered(
				gui, light_x, btn_y, light_w, btn_h, layer + 1,
				h_light and hud_panel_color(230) or hud_panel_color(90)
			)
			local act_light_w = BarUI.measure_text(gui, light_label)
			BarUI.draw_text_px(
				gui, light_label,
				floor(light_x + (light_w - act_light_w) * 0.5),
				floor(btn_y + btn_h * 0.5 - light_th * 0.34),
				layer + 2, h_light and y_col or hud_text_color(), nil
			)

			BarUI.draw_box_bordered(
				gui, spd_x, btn_y, spd_w, btn_h, layer + 1,
				h_spd and hud_panel_color(230) or hud_panel_color(90)
			)
			local act_spd_w = BarUI.measure_text(gui, spd_label)
			BarUI.draw_text_px(
				gui, spd_label,
				floor(spd_x + (spd_w - act_spd_w) * 0.5),
				floor(btn_y + btn_h * 0.5 - spd_th * 0.34),
				layer + 2, h_spd and y_col or hud_text_color(), nil
			)

			BarUI.draw_box_bordered(
				gui, exit_x, btn_y, exit_w, btn_h, layer + 1,
				h_exit and hud_panel_color(230) or hud_panel_color(90)
			)
			BarUI.draw_text_px(
				gui, exit_label,
				floor(exit_x + (exit_w - exit_tw) * 0.5),
				floor(btn_y + btn_h * 0.5 - exit_th * 0.34),
				layer + 2, h_exit and Color(255, 255, 100, 100) or hud_text_color(), nil
			)

			-- 4) 中间战斗强度波形（上下对称声调条；扫描未完前在轨道内部画平线与提示）
			local head_x = track_x + floor(cur_frac * track_w + 0.5)
			if sc and sc.done and sc.num_secs > 0 then
				local max_v = sc.max_intensity or 0
				local cols = sc.num_secs
				local step_sec = 1
				if track_w / cols < 2 then
					cols = mmax(1, floor(track_w / 2))
					step_sec = sc.num_secs / cols
				end
				local col_unplayed = make_color(CFG.COLOR_UNPLAYED)
				local has_gap = (track_w / cols) >= 3.0
				for i = 1, cols do
					local val = 0
					if step_sec == 1 then
						local b = sc.bins[i]
						val = b and b.intensity or 0
					else
						local s1 = floor((i - 1) * step_sec) + 1
						local s2 = mmin(sc.num_secs, floor(i * step_sec) + 1)
						for k = s1, s2 do
							local b = sc.bins[k]
							if b and b.intensity > val then val = b.intensity end
						end
					end
					local cx1 = track_x + floor((i - 1) * track_w / cols)
					local cx2 = track_x + floor(i * track_w / cols)
					local cw = mmax(1, (cx2 - cx1) - (has_gap and 1 or 0))
					local bar_half
					if max_v > 0 and val > 0 then
						local lin = mmin(1.0, val / max_v)
						local shaped = 0.30 * lin + 0.70 * math.sqrt(lin)
						bar_half = mmax(2, floor(shaped * (half_wave - 1) + 0.5))
					else
						bar_half = 1
					end
					local is_played = (cx1 + cw * 0.5) <= head_x
					BarUI.draw_rect_px(
						gui, cx1, mid_y - bar_half, cw, bar_half * 2,
						layer + 1.5, is_played and y_col or col_unplayed
					)
				end
			else
				-- 扫描未完成时画平线（扫描提示放在轨道内部，不突出到条外遮挡 HUD）
				local pw = head_x - track_x
				if pw > 0 then
					BarUI.draw_rect_px(gui, track_x, mid_y - 1, pw, 2, layer + 1.5, y_col)
				end
				if pw < track_w then
					BarUI.draw_rect_px(gui, head_x, mid_y - 1, track_w - pw, 2, layer + 1.5, make_color(CFG.COLOR_UNPLAYED))
				end
				if sc and not sc.done then
					local scan_txt = ui.is_chinese and "波形扫描中..." or "Scanning..."
					local stw, sth = BarUI.measure_text(gui, scan_txt)
					BarUI.draw_text_px(gui, scan_txt, floor(track_x + (track_w - stw) * 0.5), floor(mid_y + 4 * bs), layer + 2, hud_text_color(200), 160)
				end
			end

			-- 5) 波形上方关键时刻标记（4 色小倒三角，全部容纳在条内）
			if sc and sc.done and #sc.markers > 0 then
				for i = 1, #sc.markers do
					local mk = sc.markers[i]
					local mk_x = track_x + floor((mmin(dur, mmax(0, mk.t_ms)) / dur) * track_w + 0.5)
					local is_hov = (hovered_marker == mk)
					BarUI.draw_marker_triangle(
						gui, mk_x, mark_tip_y,
						is_hov and (mark_h + 1) or mark_h,
						layer + 2.5,
						make_color(BarUI.marker_color(mk.kind)),
						is_hov
					)
				end
			end

			-- 6) 播放头（亮白竖线 + 顶部小把手）
			local head_col = Color(255, 255, 255, 255)
			BarUI.draw_rect_px(gui, head_x - 1, mid_y - half_wave - 1, 2, half_wave * 2 + 4, layer + 3, head_col)
			local knob_w = mmax(6, floor(7 * bs))
			local knob_h = mmax(3, floor(3 * bs))
			BarUI.draw_rect_px(gui, floor(head_x - knob_w * 0.5), mid_y + half_wave + 2, knob_w, knob_h, layer + 3.2, head_col)

			-- 7) 拖动虚影播放头与时间 / 鼠标悬停标记或时间气泡（仅在交互时按需浮现）
			local tip_text = nil
			local tip_anchor_x = nil

			if ui.dragging then
				local gx = track_x + floor((mmin(dur, mmax(0, ui.drag_ms)) / dur) * track_w + 0.5)
				BarUI.draw_rect_px(gui, gx - 1, mid_y - half_wave - 1, 2, half_wave * 2 + 4, layer + 3.5, Color(200, 255, 255, 255))
				BarUI.draw_rect_px(gui, floor(gx - knob_w * 0.5), mid_y + half_wave + 2, knob_w, knob_h, layer + 3.6, y_col)
				tip_text = format_mmss(ui.drag_ms)
				tip_anchor_x = gx
			elseif hovered_marker then
				tip_text = BarUI.format_marker_tooltip(hovered_marker)
				tip_anchor_x = hovered_marker_x
			elseif h_track and has_mouse then
				local hover_ms = x_to_ms(mx)
				local hx = mmin(track_x + track_w, mmax(track_x, floor(mx + 0.5)))
				BarUI.draw_rect_px(gui, hx, mid_y - half_wave, 1, half_wave * 2, layer + 2.8, Color(115, 255, 255, 255))
				tip_text = format_mmss(hover_ms)
				tip_anchor_x = hx
			end

			if tip_text and tip_anchor_x then
				local ttw, tth = BarUI.measure_text(gui, tip_text)
				local box_w = floor(ttw + 12 * bs)
				local box_h = floor(tth + 6 * bs)
				local box_x = floor(tip_anchor_x - box_w * 0.5)
				if box_x < bar_x then box_x = bar_x end
				if box_x + box_w > bar_x + bar_w then box_x = bar_x + bar_w - box_w end
				local box_y = bar_y + bar_h + floor(5 * bs)
				BarUI.draw_box_bordered(gui, box_x, box_y, box_w, box_h, layer + 4, hud_panel_color(220))
				BarUI.draw_text_px(
					gui, tip_text,
					floor(box_x + 6 * bs), floor(box_y + box_h * 0.5 - tth * 0.34),
					layer + 4.5, hud_text_color(), nil
				)
			end

				-- 8) 无原版 CursorManager 时的软光标兜底
				if not has_engine_cursor and has_mouse then
					BarUI.draw_rect_px(gui, floor(mx) - 1, floor(my) - 7, 2, 14, layer + 6, y_col)
					BarUI.draw_rect_px(gui, floor(mx) - 7, floor(my) - 1, 14, 2, layer + 6, y_col)
				end
			end

			-- 玩家 HUD 面板边框：跟随模式下常驻细黄框标出当前跟随玩家，悬停任意卡片显示高亮框提示可左键切换
			if not R.hud_hidden then
				local function draw_hud_outline(rect, bw, bcol, z_off)
					local hx, hy, hw, hh = floor(rect.x), floor(rect.y), floor(rect.w), floor(rect.h)
					BarUI.draw_rect_px(gui, hx - bw, hy - bw, hw + bw * 2, bw, layer + z_off, bcol)
					BarUI.draw_rect_px(gui, hx - bw, hy + hh, hw + bw * 2, bw, layer + z_off, bcol)
					BarUI.draw_rect_px(gui, hx - bw, hy, bw, hh, layer + z_off, bcol)
					BarUI.draw_rect_px(gui, hx + hw, hy, bw, hh, layer + z_off, bcol)
				end
				if R.cam_mode >= 1 then
					local active_rect = R.hud_panel_rects[R.cam_mode]
					if active_rect and (not hovered_hud or hovered_hud.slot ~= active_rect.slot) then
						draw_hud_outline(active_rect, mmax(1, floor(1.5 * bs)), Color(165, 255, 190, 17), 0.8)
					end
				end
				if hovered_hud then
					local bcol = (R.cam_mode == hovered_hud.slot)
						and Color(245, 255, 230, 110)
						or Color(225, 255, 190, 17)
					draw_hud_outline(hovered_hud, mmax(2, floor(2 * bs)), bcol, 1.0)
				end
			end

			-- 中央播放/暂停大图标（进度条收起时平滑淡出，不与进度条重叠）
			if ui.play_icon_alpha and ui.play_icon_alpha > 0 then
				BarUI.draw_center_play_icon(gui, sw, sh, bs, layer, p, ui.play_icon_alpha)
			end

			-- 通用小提示（展开态与收起态均画在同一安全位置）
			BarUI.draw_toast(gui, sw, sh, lay, layer, now)
		end)

		-- 无论绘制是否出错，强制恢复 HdGui 缩放与位移状态，避免污染原版 HUD
		pcall(function()
			gui:set_ignore_position_scale(false)
			gui:set_ignore_size_scale(false)
			gui:move(Vector3.zero())
		end)
		if not ok_draw and not R.logged_bar_draw_err then
			R.logged_bar_draw_err = true
			log_msg("进度条绘制异常: " .. tostring(err_draw), "WARN")
		end
	end

	local function handle_replay_keyboard()
		local p = R.player
		if not p then return end
		-- 进度条（鼠标）请求的退出 / 跳转留到这里（每帧开头）执行，和键盘跳转同一个时机；
		-- 2026-11-27 实测在画界面途中直接跳转后闪退过一次
		if R.ui.pending_exit then
			R.ui.pending_exit = nil
			exit_replay_to_ship("BAR_EXIT")
			return
		end
		if R.ui.pending_seek_ms then
			local ms = R.ui.pending_seek_ms
			R.ui.pending_seek_ms = nil
			p:seek(ms)
		end
		local k = ensure_keys_resolved()

		-- ESC：消息记录框开着先关它（不算第一下）；否则 3 秒内按两下退出回放
		if key_pressed(k.esc) then
			if R.chat_open then
				R.chat_open = false
				R.ui.esc_confirm_until = 0
				log_msg("ESC 关闭消息记录框", "INFO")
				return
			end
			local now = os.clock()
			if R.ui.esc_confirm_until and now <= R.ui.esc_confirm_until then
				R.ui.esc_confirm_until = 0
				exit_replay_to_ship("ESC_TWICE")
				return
			end
			BarUI.detect_locale_only()
			R.ui.esc_confirm_until = now + CFG.ESC_EXIT_CONFIRM_SEC
			R.ui.last_mouse_move = now
			BarUI.show_toast(
				R.ui.is_chinese and "再按一次 ESC 退出回放" or "Press ESC again to exit replay",
				CFG.ESC_EXIT_CONFIRM_SEC
			)
			log_msg("ESC 第一次按下，等待再次确认退出", "INFO")
			return
		end
		-- 空格与小键盘 5：暂停 / 继续
		if key_pressed(k.space) or key_pressed(k.pause) then
			BarUI.toggle_pause(p)
		end
		-- 左右方向键与小键盘 4/6：-10s / +10s；上下方向键（上=往后时间）与小键盘 3/1：+60s / -60s
		if key_pressed(k.left) or key_pressed(k.back_10) then
			p:seek(p.time_ms - CFG.SEEK_STEP_SMALL_MS)
			BarUI.trigger_play_icon()
		elseif key_pressed(k.right) or key_pressed(k.fwd_10) then
			p:seek(p.time_ms + CFG.SEEK_STEP_SMALL_MS)
			BarUI.trigger_play_icon()
		elseif key_pressed(k.down) or key_pressed(k.back_60) then
			p:seek(p.time_ms - CFG.SEEK_STEP_LARGE_MS)
			BarUI.trigger_play_icon()
		elseif key_pressed(k.up) or key_pressed(k.fwd_60) then
			p:seek(p.time_ms + CFG.SEEK_STEP_LARGE_MS)
			BarUI.trigger_play_icon()
		end
		if key_pressed(k.light) then
			BarUI.toggle_light()
		end
		if key_pressed(k.tab) then
			R.hud_hidden = not R.hud_hidden
			BarUI.detect_locale_only()
			BarUI.show_toast(
				R.hud_hidden
					and (R.ui.is_chinese and "已隐藏界面（Tab 显示）" or "HUD hidden (Tab to show)")
					or (R.ui.is_chinese and "已显示界面" or "HUD shown"),
				CFG.TOAST_TOGGLE_SEC
			)
			log_msg(R.hud_hidden and "回放隐藏 HUD (Tab)" or "回放显示 HUD (Tab)", "INFO")
		end
		if key_pressed(k.chat) then
			R.chat_open = not R.chat_open
			log_msg(R.chat_open and "回放打开消息记录框" or "回放关闭消息记录框", "INFO")
		end
		if key_pressed(k.slower) then
			local sp = p:step_speed(-1)
			log_msg(sformat("回放倍速 -> %.2fx", sp), "INFO")
		elseif key_pressed(k.faster) then
			local sp = p:step_speed(1)
			log_msg(sformat("回放倍速 -> %.2fx", sp), "INFO")
		end
		if key_pressed(k.cam_toggle) then
			BarUI.toggle_cam_mode("V键")
		elseif key_pressed(k.cam_next) or key_pressed(k.cam_alt) then
			local slots = CoreUtil.collect_cam_slots(R.nrec and R.nrec.roster, R.state_game and R.state_game.players)
			local nxt = CoreUtil.next_cam_slot(R.cam_mode, slots)
			BarUI.set_cam_mode(nxt, "数字键")
		else
			local dir = 0
			if key_pressed(k.cam_w) or key_pressed(k.cam_a) then dir = dir - 1 end
			if key_pressed(k.cam_s) or key_pressed(k.cam_d) then dir = dir + 1 end
			if dir ~= 0 then
				local slots = CoreUtil.collect_cam_slots(R.nrec and R.nrec.roster, R.state_game and R.state_game.players)
				local nxt = CoreUtil.step_cam_slot(R.cam_mode, slots, dir)
				BarUI.set_cam_mode(nxt, "WASD")
			end
		end
	end

	local function poll_command_file()
		local dir = hellbox_dir()
		if not dir then return end
		local cpath = dir .. "netplay-cmd.txt"
		local f = io.open(cpath, "rb")
		if not f then return end
		local content = f:read("*a")
		f:close()
		if not content or content == "" then return end

		-- 消费命令文件（优先删除，失败则截断清空）
		local removed = pcall(os.remove, cpath)
		if not removed then
			local wf = io.open(cpath, "wb")
			if wf then wf:close() end
		end

		local p = R.player
		if not p then return end

		for line in string.gmatch(content, "[^\r\n]+") do
			local cmd = trim_line(line)
			if cmd ~= "" and ssub(cmd, 1, 1) ~= "#" then
				local low = string.lower(cmd)
				local seek_arg = smatch(low, "^seek%s+([%-%d%.]+)")
				local speed_arg = smatch(low, "^speed%s+([%d%.]+)")
				local cam_arg = smatch(low, "^cam%s+(%S+)")
				if seek_arg then
					local sec = tonumber(seek_arg)
					if sec then
						p:seek(sec * 1000)
					end
				elseif low == "pause" then
					p.paused = true
				elseif low == "resume" or low == "play" then
					if p.ended then p:seek(0) end
					p.paused = false
				elseif low == "toggle" then
					p.paused = not p.paused
				elseif speed_arg then
					local sp = tonumber(speed_arg)
					if sp then
						p:set_speed(sp)
						log_msg(sformat("命令设定倍速 -> %.2fx", p.speed), "INFO")
					end
				elseif cam_arg then
					if cam_arg == "all" or cam_arg == "0" or cam_arg == "shared" then
						BarUI.set_cam_mode(0, "命令")
					else
						local slot = tonumber(smatch(cam_arg, "(%d+)"))
						if slot and slot >= 1 and slot <= CFG.MP8_MAX_PLAYERS then
							BarUI.set_cam_mode(slot, "命令")
						end
					end
				elseif low == "stop" or low == "exit" then
					exit_replay_to_ship("cmd:stop")
					return
				end
			end
		end
	end

	-- 旧版角落文字栏已由 BarUI.update_and_draw 替代（挂载在 Hud.update 每帧一次）

	-- -------------------------------------------------------------------------
	-- 基础层挂钩（Foundation 类 + _G.GameSession + Unit.level）
	-- 所有钩子首行判断 R.active，未启用回放时 0 开销直通
	-- -------------------------------------------------------------------------
	local function hook_foundation()
		if R.hooked.foundation then return end
		R.hooked.foundation = true

		-- =====================================================================
		-- 2026-12-10 性能（按需装卸）：GameSession.*（23 个）、EntityAux.owned/owner/owned_go_id/owner_go_id、
		-- GameObjectFieldsReplicator.read_fields/write_fields、NetworkRouter.transmit_*、Unit.level / Unit.flow_event
		-- 都是每帧 / 每个实体都会调的高频基础 API。这些钩子只在 R.active（回放中）才做事，以前加载时就常驻，
		-- 平时（HD1 win32 是 jit.off() 纯解释器）每次调用都白多一层 Lua 帧。
		-- 现在：R.active 置 true 时 R.install_replay_hooks() 装上，cleanup_replay_state 置 false 时
		-- R.uninstall_replay_hooks() 成对还原；WorldManager 每帧再对一次账（R.active 与装没装不一致就补装 / 补卸）。
		-- 核对过原版（lua_src + foundation 反编译）：foundation 的 entity_aux / entity_spawner / level_aux /
		-- game_object_fields_replicator 在文件头缓存的是开机时的原版函数（foundation 比 MOD 先加载，以前常驻时也拦不到）；
		-- lua_src 的游戏脚本全部现查全局（没有文件头缓存），HellBox 其它脚本也没有在加载时缓存这些函数，延迟替换照样生效。
		-- 每个钩子在 R.active == false 时都是原样直通，所以「只在回放期装着」与「常驻」行为完全一致。
		-- 还原时只还原仍是我们包装的那一层；若期间被别的脚本包在外面（摘不掉），记进 stuck，留在链里照常直通，下次不重复包。
		-- =====================================================================
		local DYN = R._dyn_hooks or { list = {}, installed = false, stuck = {} }
		R._dyn_hooks = DYN

		local function dyn_wrap(tbl, name, factory)
			if raw_type(tbl) ~= "table" then return end
			local st = DYN.stuck[tbl]
			if st and st[name] then return end
			local orig = tbl[name]
			if raw_type(orig) ~= "function" then return end
			local w = factory(orig)
			tbl[name] = w
			DYN.list[#DYN.list + 1] = { tbl = tbl, name = name, orig = orig, wrapper = w }
		end

		R.install_replay_hooks = function()
			if DYN.installed then return end
			DYN.installed = true

			-- 1. _G.GameSession 动态调用全量转发到 VirtualGameSession
			local gs = rawget(_G, "GameSession")
			if raw_type(gs) == "table" then
				local gs_methods = {
					"in_session", "game_session_host", "other_peers", "synchronized_peers", "peers",
					"host_error", "broken_connection", "wants_to_leave", "leave", "shutdown_game_session_host",
					"make_game_session_host", "game_object_exists", "game_object_type", "game_object_is_type",
					"game_object_owned", "game_object_owner", "objects_owned_by",
					"game_object_field", "game_object_field_batched",
					"set_game_object_field", "create_game_object", "destroy_game_object", "migrate_game_object",
				}
				for i = 1, #gs_methods do
					local mname = gs_methods[i]
					dyn_wrap(gs, mname, function(orig)
						return function(session, ...)
							if R.active and session == R.vsession then
								return session[mname](session, ...)
							end
							return orig(session, ...)
						end
					end)
				end
			end

			-- 2. EntityAux（foundation__lua__entity__entity_aux.lua:4-5 本地缓存了 game_object_owned/owner）
			local ea = rawget(_G, "EntityAux")
			if raw_type(ea) == "table" then
				dyn_wrap(ea, "owned", function(orig_owned)
					return function(unit)
						if R.active and R.vsession then return false end
						return orig_owned(unit)
					end
				end)
				dyn_wrap(ea, "owned_go_id", function(orig_owned_gid)
					return function(go_id)
						if R.active and R.vsession then return false end
						return orig_owned_gid(go_id)
					end
				end)
				dyn_wrap(ea, "owner", function(orig_owner)
					return function(unit)
						if R.active and R.vsession then
							local gid = ea.go_id and ea.go_id(unit)
							return R.vsession:game_object_owner(gid)
						end
						return orig_owner(unit)
					end
				end)
				dyn_wrap(ea, "owner_go_id", function(orig_owner_gid)
					return function(go_id)
						if R.active and R.vsession then
							return R.vsession:game_object_owner(go_id)
						end
						return orig_owner_gid(go_id)
					end
				end)
			end

			-- 4. GameObjectFieldsReplicator（foundation__lua__component__game_object_fields_replicator.lua:1-2 本地缓存；
			--    BaseComponent.write_game_objects 每次现取 replicator.write_fields，read_game_object_fields 现查方法）
			local gofr = rawget(_G, "GameObjectFieldsReplicator")
			if raw_type(gofr) == "table" then
				dyn_wrap(gofr, "read_fields", function(orig_read)
					return function(self, ctx)
						if not R.active or self.network_session ~= R.vsession then
							return orig_read(self, ctx)
						end
						local conv_ctx = self.conversion_context
						local vs = self.network_session
						local go_id = ctx.go_id
						local state = ctx.state
						local nfields = ctx.network_fields
						if not go_id or not state or not nfields then return end
						for i = 1, #nfields do
							local fdef = nfields[i]
							local fname = fdef.name
							local val = vs:game_object_field(go_id, fname)
							if val ~= nil then
								if fdef.read then
									state[fname] = fdef.read(val, conv_ctx, state[fname])
								else
									state[fname] = val
								end
							end
						end
					end
				end)
				dyn_wrap(gofr, "write_fields", function(orig_write)
					return function(self, ctx)
						if R.active and self.network_session == R.vsession then
							return
						end
						return orig_write(self, ctx)
					end
				end)
			end

			-- 6. NetworkRouter：拦截所有发往房主/远端的出站 RPC
			local nr = rawget(_G, "NetworkRouter")
			if raw_type(nr) == "table" then
				local tx_names = {
					"transmit_to_all", "transmit_to_all_others", "transmit_to_all_others_except",
					"transmit_to", "transmit_to_specified",
				}
				for i = 1, #tx_names do
					dyn_wrap(nr, tx_names[i], function(orig)
						return function(self, ...)
							if R.active then
								return
							end
							return orig(self, ...)
						end
					end)
				end
			end

			-- 7. Unit.level 与 Unit.flow_event 垫片（支撑关卡残骸克隆恢复 & 退路模式）
			local u_tbl = rawget(_G, "Unit")
			if raw_type(u_tbl) == "table" then
				dyn_wrap(u_tbl, "level", function(orig_level)
					return function(unit)
						if R.active and unit then
							local ov = R.unit_level_override[unit]
							if ov ~= nil then
								return ov
							end
						end
						return orig_level(unit)
					end
				end)
				dyn_wrap(u_tbl, "flow_event", function(orig_flow)
					local oneway_level_flows = {
						on_dead = true,
						set_dead = true,
						on_upgrade = true,
						on_activate = true,
						on_complete = true,
						do_animation = true,
					}
					return function(unit, event_name)
						if R.active and unit then
							-- 需求 1：Seek 及后置步进期间屏蔽死亡惨叫与血花 flow，放行静默 set_dead
							-- 【源码】lua__components__health_component.lua:329-341
							if R.suppress_death_fx and (event_name == "on_dead" or event_name == "on_bleed_dead") then
								return
							end
							-- 需求 1b：Seek 新建已断带/已倒地敌怪（如生化坦克 cyborg_ifv）补发 on_downed
							-- 原版 HealthComponent.update_slaves 首帧将 old_hitpoints 置为 constitution(-1000)，
							-- 导致 hitpoints<=0 的 Seek 新建敌怪跳过 on_downed 只发 set_downed；而 cyborg_ifv.unit
							-- 只监听 on_downed（无 set_downed 节点），断带冒烟/停履带表现完全不触发。
							-- 【源码】lua__components__health_component.lua:313-364 / cyborg_ifv.unit flow
							if event_name == "on_downed" then
								local ea_g = rawget(_G, "EntityAux")
								if ea_g and ea_g.has_component and ea_g.state and ea_g.has_component(unit, "health") then
									local hst = ea_g.state(unit, "health")
									if raw_type(hst) == "table" then
										hst._hb_rp_on_downed = true
									end
								end
							elseif event_name == "on_revive" then
								local ea_g = rawget(_G, "EntityAux")
								if ea_g and ea_g.has_component and ea_g.state and ea_g.has_component(unit, "health") then
									local hst = ea_g.state(unit, "health")
									if raw_type(hst) == "table" then
										hst._hb_rp_on_downed = nil
									end
								end
							elseif event_name == "set_downed" then
								local ea_g = rawget(_G, "EntityAux")
								if ea_g and ea_g.has_component and ea_g.state
									and ea_g.has_component(unit, "enemy") and ea_g.has_component(unit, "health") then
									local hst = ea_g.state(unit, "health")
									if raw_type(hst) == "table" and not hst._hb_rp_on_downed then
										hst._hb_rp_on_downed = true
										orig_flow(unit, "on_downed")
									end
								end
							end
							-- 需求 2：侦测关卡实体单向 flow 变化（残骸/升级/激活/发射等），登记供往回拖原地换新
							local lid = R.level_unit_to_id[unit]
							if lid then
								if event_name == "on_dead" or event_name == "set_dead" then
									if CFG.WRECK_RECOVERY_MODE == "keep_intact" then
										return
									end
									R.wrecked_level_ids[lid] = true
									R.dirty_level_ids[lid] = true
									if R.player then
										R.player:note_level_change(lid, R.player.time_ms)
									end
								elseif oneway_level_flows[event_name] then
									R.dirty_level_ids[lid] = true
									if R.player then
										R.player:note_level_change(lid, R.player.time_ms)
									end
								end
							end
						end
						return orig_flow(unit, event_name)
					end
				end)
			end

			-- 8. PredictionUtility：
			--    a) 回放中关闭客机本地血量/护盾/状态预测，完全以 .nrec 录像流为准（防断带坦克/首领提前扣穿或假冒火）
			--    b) 缩短本地确定性回放流的一阶插值滞后（原版 k=4/5/15 为广域网抗抖动，叠加后位移延迟达 250~450ms、转向延迟 67~200ms，
			--       导致滑步、飞扑脱节、甩枪/炮塔开火指歪；提升至适配 30Hz 录制的区间，既保持 60/120fps 平滑不抖动，又将滞后压缩到 ~30~45ms）
			--    【源码】lua__utility__prediction_utility.lua:3-43 / mover_component.lua:463,498 / navmesh_mover_component.lua:245 / character_component.lua:663
			local pu = rawget(_G, "PredictionUtility")
			if raw_type(pu) == "table" then
				local auth_names = {
					"is_health_authoritative",
					"is_shield_authoritative",
					"is_status_authoritative",
				}
				for i = 1, #auth_names do
					dyn_wrap(pu, auth_names[i], function(orig)
						return function(unit)
							if R.active then
								return false
							end
							return orig(unit)
						end
					end)
				end
				dyn_wrap(pu, "interp_position", function(orig)
					return function(target, last, dt, k)
						if R.active and raw_type(k) == "number" then
							if k <= 2 then
								k = 14
							elseif k <= 5 then
								k = 22
							elseif k <= 10 then
								k = 25
							end
						end
						return orig(target, last, dt, k)
					end
				end)
				dyn_wrap(pu, "interp_normalized_rotation_angle", function(orig)
					return function(target, last, dt, k)
						if R.active and raw_type(k) == "number" then
							if k <= 5 then
								k = 25
							elseif k <= 15 then
								k = 32
							end
						end
						return orig(target, last, dt, k)
					end
				end)
			end

			-- 9. 武器从机换弹 HUD 进度同步与收尾/打断还原（原版只在 update_masters 维护 is_reloading/reload_time/reload_duration，
			--    且 Firearm/Launcher/Flameweapon 无 reload_done RPC、Launcher/Flameweapon 无 reload_abort RPC；这里按需挂钩，平时零开销）
			--    【源码】lua__hud__hud.lua:2059-2075, 2392-2407 / firearm_component.lua:223-268, 451-477 / launcher_component.lua:19,294 / flameweapon_component.lua:21,203
			local rs = R.reload_sync
			if raw_type(rs) ~= "table" then
				local WEAPON_COMPS = {
					{ global = "FirearmComponent", name = "firearm", is_beam = false },
					{ global = "LauncherComponent", name = "launcher", is_beam = false },
					{ global = "BeamweaponComponent", name = "beamweapon", is_beam = true },
					{ global = "FlameweaponComponent", name = "flameweapon", is_beam = false },
				}
				local RELOAD_ABORT_ANIM_EVENTS = {
					roll_forward = true,
					jumppack_jump = true,
					knockback_down = true,
					knockback_down_sword = true,
					ragdoll_die = true,
					grenade_pull = true,
					grenade_throw = true,
					radio_activate = true,
					map_open = true,
					sheath = true,
					downed_get_up = true,
					aim = true,
					aim_hip = true,
				}
				local function get_weapon_info_safe(unit, st)
					if raw_type(st) == "table" and raw_type(st.weapon_info) == "table" then
						return st.weapon_info
					end
					local ls = rawget(_G, "LoadoutSettings")
					if raw_type(ls) == "table" and raw_type(ls.get_upgraded_settings) == "function" then
						local ok_s, s = pcall(ls.get_upgraded_settings, unit)
						if ok_s and raw_type(s) == "table" and raw_type(s.weapon_info) == "table" then
							return s.weapon_info
						end
					end
					local lsm = rawget(_G, "LuaSettingsManager")
					if raw_type(lsm) == "table" and raw_type(lsm.get_settings_by_unit) == "function" then
						local ok_s, s = pcall(lsm.get_settings_by_unit, lsm, unit)
						if ok_s and raw_type(s) == "table" and raw_type(s.weapon_info) == "table" then
							return s.weapon_info
						end
					end
					return nil
				end
				local function clear_reload_fields(st)
					st.is_reloading = false
					st.reload_time = -1
					st._hb_rp_el = nil
					st._hb_rp_grace = nil
					st._hb_rp_min_rn = nil
					st._hb_rp_downed = nil
				end
				rs = {
					WEAPON_COMPS = WEAPON_COMPS,
					RELOAD_ABORT_ANIM_EVENTS = RELOAD_ABORT_ANIM_EVENTS,
					start = function(unit, comp_name, is_fast)
						if not (unit and Unit and Unit.alive and Unit.alive(unit)) then return end
						local ea_g = rawget(_G, "EntityAux")
						if not (ea_g and ea_g.has_component and ea_g.state and ea_g.has_component(unit, comp_name)) then return end
						local st = ea_g.state(unit, comp_name)
						if raw_type(st) ~= "table" then return end
						local is_beam = (comp_name == "beamweapon")
						local dur = nil
						-- BeamweaponComponent.reload_slave 已算好含升级的 reload_duration 且无 weapon_info；其它武器直接走 st.weapon_info 区分快/慢换弹
						if is_beam and raw_type(st.reload_duration) == "number" and st.reload_duration > 0 then
							dur = st.reload_duration
						else
							local wi = get_weapon_info_safe(unit, st)
							if is_fast and wi and raw_type(wi.reload_duration_fast) == "number" and wi.reload_duration_fast > 0 then
								dur = wi.reload_duration_fast
							elseif wi and raw_type(wi.reload_duration) == "number" and wi.reload_duration > 0 then
								dur = wi.reload_duration
							elseif raw_type(st.reload_duration) == "number" and st.reload_duration > 0 then
								dur = st.reload_duration
							else
								dur = 1.5
							end
						end
						st.reload_duration = dur
						st.reload_time = dur
						st.is_reloading = true
						st._hb_rp_mags = st.num_mags
						st._hb_rp_rn = st.rounds_normalized
						st._hb_rp_min_rn = st.rounds_normalized
						st._hb_rp_heat = st.heat
						st._hb_rp_el = 0
						st._hb_rp_grace = nil
						st._hb_rp_downed = nil
						if ea_g.has_component(unit, "equipment") then
							local eq = ea_g.state(unit, "equipment")
							local w = raw_type(eq) == "table" and eq.wielder or nil
							if w and Unit.alive(w) and ea_g.has_component(w, "health") then
								local wh = ea_g.state(w, "health")
								if raw_type(wh) == "table" then
									st._hb_rp_downed = wh.is_downed == true
								end
							end
						end
					end,
					stop = function(unit, comp_name, fire_abort_flow)
						if not (unit and Unit and Unit.alive and Unit.alive(unit)) then return end
						local ea_g = rawget(_G, "EntityAux")
						if not (ea_g and ea_g.has_component and ea_g.state and ea_g.has_component(unit, comp_name)) then return end
						local st = ea_g.state(unit, comp_name)
						if raw_type(st) ~= "table" then return end
						local was_rel = st.is_reloading == true
						clear_reload_fields(st)
						if fire_abort_flow and was_rel and Unit.flow_event then
							pcall(Unit.flow_event, unit, "reload_aborted")
						end
					end,
					abort_wielder_weapon = function(char_unit)
						if not (char_unit and Unit and Unit.alive and Unit.alive(char_unit)) then return end
						local ea_g = rawget(_G, "EntityAux")
						if not (ea_g and ea_g.has_component and ea_g.state and ea_g.has_component(char_unit, "inventory")) then return end
						local inv = ea_g.state(char_unit, "inventory")
						local w = raw_type(inv) == "table" and inv.current_weapon or nil
						if not (w and Unit.alive(w)) then return end
						for ci = 1, #WEAPON_COMPS do
							local cn = WEAPON_COMPS[ci].name
							if ea_g.has_component(w, cn) then
								local st = ea_g.state(w, cn)
								if raw_type(st) == "table" and st.is_reloading then
									-- Launcher / Flameweapon 原版没有 rpc_firearm_reload_abort，需补发 reload_aborted 停掉换弹音效与动画
									local need_flow = (cn == "launcher" or cn == "flameweapon")
									rs.stop(w, cn, need_flow)
								end
								return
							end
						end
					end,
					tick_slaves = function(entities, dt, is_beam, comp_name)
						if raw_type(entities) ~= "table" then return end
						local step_dt = raw_type(dt) == "number" and dt or 0
						if step_dt <= 0 then return end
						local ea_g = rawget(_G, "EntityAux")
						for unit, ext in pairs(entities) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.is_reloading then
								local outcome = nil -- "completed" | "aborted"
								local beam_vanilla_done = false
								if not (unit and Unit and Unit.alive and Unit.alive(unit)) then
									outcome = "aborted"
								else
									local dur = raw_type(st.reload_duration) == "number" and st.reload_duration > 0 and st.reload_duration or 1.5
									if not is_beam then
										if st._hb_rp_grace == nil then
											st.reload_time = (raw_type(st.reload_time) == "number" and st.reload_time or 0) - step_dt
										end
									else
										if raw_type(st.reload_time) ~= "number" or st.reload_time < 0 then
											beam_vanilla_done = true
										end
									end
									local el = (st._hb_rp_el or 0) + step_dt
									st._hb_rp_el = el
									-- 追踪换弹期间 rounds_normalized 最小值，解决高容弹匣满弹附近战术换弹无法通过初始值判定回满的问题
									if raw_type(st.rounds_normalized) == "number" then
										if raw_type(st._hb_rp_min_rn) ~= "number" or st.rounds_normalized < st._hb_rp_min_rn then
											st._hb_rp_min_rn = st.rounds_normalized
										end
									end
									local mags_dropped = raw_type(st._hb_rp_mags) == "number" and raw_type(st.num_mags) == "number" and st.num_mags < st._hb_rp_mags
									local rounds_refilled = raw_type(st._hb_rp_min_rn) == "number" and raw_type(st.rounds_normalized) == "number" and st.rounds_normalized > st._hb_rp_min_rn + 0.02
									local beam_cooled = is_beam and raw_type(st.heat) == "number" and st.heat < 0.99
										and (raw_type(st._hb_rp_heat) ~= "number" or st._hb_rp_heat >= 0.8) and st.heat <= 0.15

									-- 提高早退保护阈值（单发装填惩罚者/宪法连装时防上一发尾包在 0.08s 误杀新一发）
									local min_el = mmax(0.18, dur * 0.45)
									if el >= min_el then
										if is_beam then
											if beam_cooled then
												outcome = "completed"
											end
										else
											-- 弹药回满优先；若仅 num_mags 下降则等 rounds_normalized 同步（或进宽限期）避免 HUD 误判换弹失败红闪
											if rounds_refilled then
												outcome = "completed"
											elseif mags_dropped and raw_type(st.rounds_normalized) == "number" and st.rounds_normalized > 0.05 then
												outcome = "completed"
											end
										end
									end

									-- 倒计时归零后给最多 0.20s 宽限期等 30Hz GO_UPDATE 弹药/热量落地，消除正常换弹触发 HUD 红闪抖动
									if not outcome then
										if is_beam then
											if beam_vanilla_done then
												if raw_type(st.heat) ~= "number" or st.heat < 1 then
													outcome = "completed"
												else
													st._hb_rp_grace = (st._hb_rp_grace or 0) + step_dt
													st.reload_time = 0
													if st._hb_rp_grace >= 0.20 then
														outcome = "completed"
													end
												end
											end
										else
											if raw_type(st.reload_time) ~= "number" or st.reload_time <= 0 then
												if st._hb_rp_grace == nil then
													-- 首次跨零只计超出 0 的余量，避免大 dt / 高倍速首帧直接把宽限期耗尽
													local over = (raw_type(st.reload_time) == "number" and st.reload_time < 0) and (-st.reload_time) or 0
													st._hb_rp_grace = over
												else
													st._hb_rp_grace = st._hb_rp_grace + step_dt
												end
												st.reload_time = 0
												if rounds_refilled or (mags_dropped and (raw_type(st.rounds_normalized) ~= "number" or st.rounds_normalized > 0.05)) then
													outcome = "completed"
												elseif st._hb_rp_grace >= 0.20 then
													outcome = (mags_dropped or rounds_refilled) and "completed" or "aborted"
												end
											end
										end
									end

									-- 持枪者状态打断检测（补齐 Launcher / Flameweapon 无 reload_abort RPC 以及倒地换弹退出无 abort 的缺口）
									if not outcome then
										if st.firing_auto == true then
											outcome = "aborted"
										elseif ea_g and ea_g.has_component and ea_g.state and ea_g.has_component(unit, "equipment") then
											local eq = ea_g.state(unit, "equipment")
											local w = raw_type(eq) == "table" and eq.wielder or nil
											if not (w and Unit.alive(w)) then
												outcome = "aborted"
											else
												if ea_g.has_component(w, "health") then
													local wh = ea_g.state(w, "health")
													if raw_type(wh) == "table" then
														if wh.is_dead then
															outcome = "aborted"
														elseif st._hb_rp_downed ~= nil and (wh.is_downed == true) ~= st._hb_rp_downed then
															outcome = "aborted"
														end
													end
												end
												if not outcome and ea_g.has_component(w, "character") then
													local wc = ea_g.state(w, "character")
													if raw_type(wc) == "table" and wc.current_seat_unit ~= nil then
														outcome = "aborted"
													end
												end
												if not outcome and ea_g.has_component(w, "inventory") then
													local wi_st = ea_g.state(w, "inventory")
													if raw_type(wi_st) == "table" then
														if wi_st.current_weapon ~= nil and wi_st.current_weapon ~= unit then
															outcome = "aborted"
														elseif wi_st.held_grenade ~= nil then
															outcome = "aborted"
														end
													end
												end
											end
										end
									end
								end

								if outcome then
									if outcome == "completed" then
										if not is_beam then
											-- 立即同步 st.rounds，确保同帧 Hud.draw_inventory 看到最新弹药显示白色成功闪光而非红闪
											if raw_type(st.rounds_normalized) == "number" and raw_type(st.magazine_capacity) == "number" then
												st.rounds = st.rounds_normalized * st.magazine_capacity
											end
											if unit and Unit and Unit.alive and Unit.alive(unit) and Unit.flow_event then
												pcall(Unit.flow_event, unit, "reload_done")
											end
										else
											-- Beamweapon 仅在原版尚未触发 reload_done 时补发，不重复触发
											if not beam_vanilla_done and unit and Unit and Unit.alive and Unit.alive(unit) and Unit.flow_event then
												st.was_overheated = false
												pcall(Unit.flow_event, unit, "reload_done")
											end
										end
									elseif outcome == "aborted" and (comp_name == "launcher" or comp_name == "flameweapon") then
										if unit and Unit and Unit.alive and Unit.alive(unit) and Unit.flow_event then
											pcall(Unit.flow_event, unit, "reload_aborted")
										end
									end
									clear_reload_fields(st)
								end
							end
						end
					end,
					clear_all = function(sg)
						local em = sg and sg.entity_manager
						if not (em and em.get_slave_entities) then return end
						for i = 1, #WEAPON_COMPS do
							local ok_s, sl = pcall(em.get_slave_entities, em, WEAPON_COMPS[i].name)
							if ok_s and raw_type(sl) == "table" then
								for _, ext in pairs(sl) do
									local st = raw_type(ext) == "table" and ext.state
									if raw_type(st) == "table" and (st.is_reloading or raw_type(st.reload_time) == "number" and st.reload_time >= 0) then
										clear_reload_fields(st)
									end
								end
							end
						end
					end,
				}
				R.reload_sync = rs
			end
			for i = 1, #rs.WEAPON_COMPS do
				local spec = rs.WEAPON_COMPS[i]
				local cls = rawget(_G, spec.global)
				if raw_type(cls) == "table" then
					local cname = spec.name
					local is_beam = spec.is_beam
					local pause_skip_ray = is_beam or (cname == "flameweapon")
					dyn_wrap(cls, "rpc_firearm_reload", function(orig)
						return function(self, sender, weapon_unit, is_fast)
							if R.active then
								rs.start(weapon_unit, cname, is_fast == true)
							end
							return orig(self, sender, weapon_unit, is_fast)
						end
					end)
					dyn_wrap(cls, "rpc_firearm_reload_abort", function(orig)
						return function(self, sender, weapon_unit)
							if R.active then
								rs.stop(weapon_unit, cname, false)
							end
							return orig(self, sender, weapon_unit)
						end
					end)
					dyn_wrap(cls, "rpc_firearm_reload_assisted_done", function(orig)
						return function(self, sender, weapon_unit)
							if R.active then
								rs.stop(weapon_unit, cname, false)
							end
							return orig(self, sender, weapon_unit)
						end
					end)
					dyn_wrap(cls, "update_slaves", function(orig)
						return function(self, entities, dt)
							-- 暂停（dt <= 0）时跳过 Beamweapon / Flameweapon 从机射线，防每帧触发命中音效/火花/流血/fire_round
							if R.active and pause_skip_ray and (raw_type(dt) ~= "number" or dt <= 0) then
								return
							end
							local r1, r2 = orig(self, entities, dt)
							if R.active then
								rs.tick_slaves(entities, dt, is_beam, cname)
							end
							return r1, r2
						end
					end)
				end
			end
			-- 9b. CharacterComponent.rpc_animation_event / MeleeComponent.rpc_melee：检测飞扑/跳包/近战/丢雷/切枪等打断换弹（补齐 Launcher/Flameweapon）
			local ch_cls = rawget(_G, "CharacterComponent")
			if raw_type(ch_cls) == "table" then
				dyn_wrap(ch_cls, "rpc_animation_event", function(orig)
					return function(self, sender, char_unit, anim_event)
						if R.active and rs.RELOAD_ABORT_ANIM_EVENTS[anim_event] then
							rs.abort_wielder_weapon(char_unit)
						end
						return orig(self, sender, char_unit, anim_event)
					end
				end)
			end
			local ml_cls = rawget(_G, "MeleeComponent")
			if raw_type(ml_cls) == "table" then
				local ml_rpcs = { "rpc_melee", "rpc_melee_special" }
				for mi = 1, #ml_rpcs do
					dyn_wrap(ml_cls, ml_rpcs[mi], function(orig)
						return function(self, sender, weapon_unit, a1, a2)
							if R.active and weapon_unit and Unit and Unit.alive and Unit.alive(weapon_unit) then
								local ea_g = rawget(_G, "EntityAux")
								if ea_g and ea_g.has_component and ea_g.state then
									for ci = 1, #rs.WEAPON_COMPS do
										local cn = rs.WEAPON_COMPS[ci].name
										if ea_g.has_component(weapon_unit, cn) then
											local st = ea_g.state(weapon_unit, cn)
											if raw_type(st) == "table" and st.is_reloading then
												rs.stop(weapon_unit, cn, cn == "launcher" or cn == "flameweapon")
											end
											break
										end
									end
								end
							end
							return orig(self, sender, weapon_unit, a1, a2)
						end
					end)
				end
			end

			-- 10. NavMeshMoverComponent.update_predictors：暂停 sim_dt == 0 防 1/0 = NaN 速度污染所有敌怪，
			--     同时每帧刷新当帧新鲜的临时 Vector3（原版不 box，直接 return 会导致第 2 帧 EnemyComponent.update_slaves 读到失效临时池 Vector3）
			--     【源码】lua__components__navmesh_mover_component.lua:233-257 / enemy_component.lua:1019-1051
			local nmm = rawget(_G, "NavMeshMoverComponent")
			if raw_type(nmm) == "table" then
				dyn_wrap(nmm, "update_predictors", function(orig)
					return function(self, entities, dt)
						if R.active and (raw_type(dt) ~= "number" or dt <= 0) then
							if raw_type(entities) == "table" and Vector3 then
								for _, ext in pairs(entities) do
									local st = raw_type(ext) == "table" and ext.state
									if raw_type(st) == "table" then
										local lp = st.last_position
										local px = (raw_type(lp) == "table" and lp.x) or st.position_x or 0
										local py = (raw_type(lp) == "table" and lp.y) or st.position_y or 0
										local pz = (raw_type(lp) == "table" and lp.z) or st.position_z or 0
										st.position = Vector3(px, py, pz)
										st.velocity = Vector3.zero()
										st.position_x, st.position_y, st.position_z = px, py, pz
									end
								end
							end
							return
						end
						return orig(self, entities, dt)
					end
				end)
			end

			-- 11. ShieldComponent.command_slave：关闭护盾预测后，有盾命中仍需把 data.power 归零阻断后续肉体受击流血/惨叫
			--     【源码】lua__components__shield_component.lua:321-362 / health_component.lua:761-796
			local sc_cls = rawget(_G, "ShieldComponent")
			if raw_type(sc_cls) == "table" then
				dyn_wrap(sc_cls, "command_slave", function(orig)
					return function(self, unit, ext, msg, data)
						local r1, r2 = orig(self, unit, ext, msg, data)
						if R.active and msg == "do_damage" and raw_type(ext) == "table" and raw_type(ext.state) == "table"
							and raw_type(ext.state.shieldpoints) == "number" and ext.state.shieldpoints > 0
							and raw_type(data) == "table" then
							data.power = 0
							data.hit_status_effects = nil
						end
						return r1, r2
					end
				end)
			end

			-- 12. EnemyComponent.remove_slave / handle_shoot_event：
			--     a) 敌怪开火中途被销毁时补发 Unit.flow_event("fire_stop") 并强毁激光/火焰粒子，防机枪循环音与坦克红线卡死
			--     b) 暂停（dt <= 0）时跳过 handle_shoot_event，防喷火敌怪/激光瞄准敌怪暂停期间每帧持续发射线与受击特效
			--     【源码】lua__components__enemy_component.lua:631-644, 1452-1606
			local ec_cls = rawget(_G, "EnemyComponent")
			if raw_type(ec_cls) == "table" then
				dyn_wrap(ec_cls, "remove_slave", function(orig)
					return function(self, unit, ext)
						if R.active and raw_type(ext) == "table" and raw_type(ext.state) == "table" then
							local st = ext.state
							local w = self.world_proxy and self.world_proxy.get_world and self.world_proxy:get_world()
							if st.shoot_event and unit and Unit and Unit.alive and Unit.alive(unit) then
								pcall(Unit.flow_event, unit, "fire_stop")
							end
							if w and World and World.destroy_particles then
								local has_playing = raw_type(World.are_particles_playing) == "function"
								if st.shoot_particle then
									local ok_p, playing = true, true
									if has_playing then ok_p, playing = pcall(World.are_particles_playing, w, st.shoot_particle) end
									if not ok_p or playing then
										pcall(World.destroy_particles, w, st.shoot_particle)
									end
									st.shoot_particle = nil
								end
								if st.flame_particle then
									local ok_p, playing = true, true
									if has_playing then ok_p, playing = pcall(World.are_particles_playing, w, st.flame_particle) end
									if not ok_p or playing then
										pcall(World.destroy_particles, w, st.flame_particle)
									end
									st.flame_particle = nil
								end
							end
						end
						return orig(self, unit, ext)
					end
				end)
				dyn_wrap(ec_cls, "handle_shoot_event", function(orig)
					return function(self, unit, ext, dt)
						if R.active and (raw_type(dt) ~= "number" or dt <= 0) then
							return
						end
						return orig(self, unit, ext, dt)
					end
				end)
			end

			-- 13. LaserSightComponent.update_slaves：暂停（dt <= 0）时跳过每帧激光瞄准射线
			--     【源码】lua__components__laser_sight_component.lua:52-93
			local ls_cls = rawget(_G, "LaserSightComponent")
			if raw_type(ls_cls) == "table" then
				dyn_wrap(ls_cls, "update_slaves", function(orig)
					return function(self, entities, dt)
						if R.active and (raw_type(dt) ~= "number" or dt <= 0) then
							return
						end
						return orig(self, entities, dt)
					end
				end)
			end

			-- 14. ExplosiveComponent.update_slaves：高速火箭/等离子/手雷撞击引爆前先对齐最新网络坐标，
			--     避免因 30Hz 位置插值滞后导致爆炸点落后实际撞击点 0.6~1.2m
			--     【源码】lua__components__explosive_component.lua:120-151
			local ex_cls = rawget(_G, "ExplosiveComponent")
			if raw_type(ex_cls) == "table" then
				dyn_wrap(ex_cls, "update_slaves", function(orig)
					return function(self, entities, dt)
						if R.active and raw_type(entities) == "table" and EntityAux and EntityAux.has_component and EntityAux.state and Vector3 then
							for u, ext in pairs(entities) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" and st.armed and not st.has_exploded and st.has_collided
									and u and Unit and Unit.alive and Unit.alive(u) then
									local p = nil
									if EntityAux.has_component(u, "throwable") then
										local tst = EntityAux.state(u, "throwable")
										p = raw_type(tst) == "table" and tst.position or nil
									elseif EntityAux.has_component(u, "homing") then
										local hst = EntityAux.state(u, "homing")
										p = raw_type(hst) == "table" and hst.position or nil
									end
									if raw_type(p) == "table" and raw_type(p.x) == "number" and raw_type(p.y) == "number" and raw_type(p.z) == "number" then
										if Unit.teleport_local_position then
											pcall(Unit.teleport_local_position, u, 0, Vector3(p.x, p.y, p.z))
										elseif Unit.set_local_position then
											pcall(Unit.set_local_position, u, 0, Vector3(p.x, p.y, p.z))
										end
									end
								end
							end
						end
						return orig(self, entities, dt)
					end
				end)
			end

			-- 15. TurretComponent / LauncherTurretComponent.remove_slave：炮塔开火中途销毁时补发 fire_end 防循环枪声卡死
			--     【源码】lua__components__turret_component.lua:258-264 / launcher_turret_component.lua:258-264
			local turret_rm_names = { "TurretComponent", "LauncherTurretComponent" }
			for ti = 1, #turret_rm_names do
				local t_cls = rawget(_G, turret_rm_names[ti])
				if raw_type(t_cls) == "table" then
					dyn_wrap(t_cls, "remove_slave", function(orig)
						return function(self, unit, ext)
							if R.active and raw_type(ext) == "table" and raw_type(ext.state) == "table" then
								local st = ext.state
								if (st.is_firing or st.was_firing) and unit and Unit and Unit.alive and Unit.alive(unit) then
									pcall(Unit.flow_event, unit, "fire_end")
								end
							end
							return orig(self, unit, ext)
						end
					end)
				end
			end

			-- 16. ArtilleryComponent.setup_slave：追踪火力覆盖裸生成的炮弹单位（不钩全局 World.spawn_unit），
			--     便于 Seek 清扫旧时刻仍在下落的炮弹，防旧炮弹在新时间点砸地爆炸
			--     【源码】lua__components__artillery_component.lua:44-66
			local art_cls = rawget(_G, "ArtilleryComponent")
			if raw_type(art_cls) == "table" then
				R.replay_artillery_units = R.replay_artillery_units or {}
				dyn_wrap(art_cls, "setup_slave", function(orig)
					return function(self, unit, ext, init_data)
						local r1, r2 = orig(self, unit, ext, init_data)
						if R.active and raw_type(ext) == "table" and raw_type(ext.state) == "table"
							and WorldManager and PhysicsWorld and PhysicsWorld.make_raycast and World and World.spawn_unit then
							local st = ext.state
							local ok_wp, wp = pcall(WorldManager.get_world_proxy, WorldManager, "game_world")
							local gw = ok_wp and wp and wp.get_world and wp:get_world()
							local pw = gw and World.physics_world and World.physics_world(gw)
							if gw and pw and st.artillery_unit_path then
								local ref_st = raw_type(weak_reference) == "function" and weak_reference(st) or { value = st }
								local function tracked_cb(hit, hit_pos, _dist, _norm, actor)
									local cur = ref_st and ref_st.value
									if hit and actor and cur and cur.artillery_unit_path then
										local ok_u, su = pcall(World.spawn_unit, gw, cur.artillery_unit_path, hit_pos)
										if ok_u and su then
											if cur.owner_unit and Unit and Unit.alive and Unit.alive(cur.owner_unit) and Unit.set_flow_variable then
												pcall(Unit.set_flow_variable, su, "owner_unit", cur.owner_unit)
											end
											local list = R.replay_artillery_units
											if raw_type(list) == "table" then
												list[#list + 1] = su
											end
										end
									end
								end
								local ok_rc, rc = pcall(PhysicsWorld.make_raycast, pw, tracked_cb, "closest", "collision_filter", "default")
								if ok_rc and rc then
									st.bomb_ray = rc
								end
							end
						end
						return r1, r2
					end
				end)
			end

			-- 17. SpawnAreaEffectComponent.update_slaves：原版在 field_active true->false 调用 PhysicsWorld.destroy 后
			--     未将 st.physics_actor 置 nil，留下悬空 C++ PxRigidActor*；回放期间立刻清 nil，杜绝后续 Seek 二次释放触发 PhysX 硬闪退
			--     【反汇编】lua/components/spawn_area_effect_component Proto #5 PC 101-110
			local sae_cls = rawget(_G, "SpawnAreaEffectComponent")
			if raw_type(sae_cls) == "table" then
				dyn_wrap(sae_cls, "update_slaves", function(orig)
					return function(self, entities, dt)
						local r1, r2 = orig(self, entities, dt)
						if R.active and raw_type(entities) == "table" then
							for _, ext in pairs(entities) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" and st.physics_actor ~= nil and not st.field_was_active then
									st.physics_actor = nil
								end
							end
						end
						return r1, r2
					end
				end)
			end

			-- 18. World.destroy_particles：回放期按需护盾（平时零开销，退出成对还原）：
			--     a) 拦截 pid == nil（原版 perk_settings 死亡/上车/停瞄直接 destroy_particles 不判 nil）
			--     b) 若引擎提供 World.are_particles_playing，跳过已失效/已销毁的粒子 ID，防止二次销毁闪退
			local w_tbl = rawget(_G, "World")
			if raw_type(w_tbl) == "table" then
				dyn_wrap(w_tbl, "destroy_particles", function(orig)
					return function(world, pid)
						if R.active then
							if pid == nil or world == nil then
								return
							end
							local playing_fn = rawget(w_tbl, "are_particles_playing")
							if raw_type(playing_fn) == "function" then
								local ok_p, playing = pcall(playing_fn, world, pid)
								if ok_p and not playing then
									return
								end
							end
						end
						return orig(world, pid)
					end
				end)
			end

			log_msg("回放基础层钩子已装上（" .. tostring(#DYN.list) .. " 个，回放结束成对还原）", "INFO")
		end

		R.uninstall_replay_hooks = function()
			if not DYN.installed then return end
			DYN.installed = false
			local restored, kept = 0, 0
			for i = #DYN.list, 1, -1 do
				local e = DYN.list[i]
				DYN.list[i] = nil
				if e.tbl[e.name] == e.wrapper then
					e.tbl[e.name] = e.orig
					restored = restored + 1
				else
					local st = DYN.stuck[e.tbl]
					if not st then
						st = {}
						DYN.stuck[e.tbl] = st
					end
					st[e.name] = true
					kept = kept + 1
				end
			end
			log_msg("回放基础层钩子已还原 " .. tostring(restored) .. " 个"
				.. (kept > 0 and ("（" .. tostring(kept) .. " 个已被别的脚本包在外层，留在链里原样直通）") or ""),
				kept > 0 and "WARN" or "INFO")
		end

		-- 3. EntitySpawner（foundation__lua__entity__entity_spawner.lua:17-19 本地缓存了 create/field/type）
		local esp = rawget(_G, "EntitySpawner")
		if raw_type(esp) == "table" then
			local orig_get_type = esp.get_game_object_entity_type
			if raw_type(orig_get_type) == "function" then
				esp.get_game_object_entity_type = function(self, go_id)
					if not R.active or self.network_session ~= R.vsession then
						return orig_get_type(self, go_id)
					end
					-- 2026-11-27 实测修：EntitySpawner 没有 game_object_types 字段（原版查
					-- network_object_info_lookup[数字索引]）；录像里 go_type 是名字，
					-- 按 network_object_types（实体类别 -> 名字列表）反查。
					local go_type = R.vsession:game_object_type(go_id)
					if go_type == nil then
						return nil
					end
					local rev = rawget(self, "_hb_netplay_type_rev")
					if not rev then
						rev = {}
						local nots = self.network_object_types
						if raw_type(nots) == "table" then
							for et, names in pairs(nots) do
								if raw_type(names) == "table" then
									for _, nm in ipairs(names) do
										rev[nm] = et
									end
								end
							end
						end
						rawset(self, "_hb_netplay_type_rev", rev)
					end
					local etype = rev[go_type]
					if etype == nil and raw_type(go_type) == "number" then
						local lk = self.network_object_info_lookup
						local info = lk and lk[go_type]
						if info then
							return info.object_type, info.entity_type
						end
					end
					if etype then
						return go_type, etype
					end
					return nil
				end
			end

			local orig_mirror = esp.mirror_entity
			if raw_type(orig_mirror) == "function" then
				esp.mirror_entity = function(self, go_id, creator_id, entity_type)
					if not R.active or self.network_session ~= R.vsession then
						return orig_mirror(self, go_id, creator_id, entity_type)
					end
					local vs = R.vsession
					local unit
					if entity_type == "level" then
						local lid = vs:game_object_field(go_id, "identifier")
						if lid and R.hidden_level_ids[lid] then
							restore_level_unit_by_id(lid)
						end
						unit = lid and self.level_id_to_unit[lid]
						if not unit or not Unit.alive(unit) then
							log_msg("mirror_entity(level) 跳过无效关卡单位 go_id=" .. tostring(go_id) .. " id=" .. tostring(lid), "WARN")
							return
						end
					elseif entity_type == "dynamic" then
						local up_id = vs:game_object_field(go_id, "unit_path")
						local upath = up_id and self.unit_paths[up_id]
						if not upath then
							log_msg("mirror_entity(dynamic) 跳过未知 unit_path go_id=" .. tostring(go_id) .. " up_id=" .. tostring(up_id), "WARN")
							return
						end
						local world = self.world_proxy:get_world()
						unit = self.spawn_mirror_unit(world, upath, vs, go_id)
					elseif entity_type == "parented" then
						local parent_gid = vs:game_object_field(go_id, "parent_go_id")
						local up_id = vs:game_object_field(go_id, "unit_path")
						local upath = up_id and self.unit_paths[up_id]
						if not upath then
							log_msg("mirror_entity(parented) 跳过未知 unit_path go_id=" .. tostring(go_id) .. " up_id=" .. tostring(up_id), "WARN")
							return
						end
						unit = parent_gid and self.dummy_entities[parent_gid]
						if unit then
							self.dummy_entities[parent_gid] = nil
						else
							local world = self.world_proxy:get_world()
							unit = self.spawn_mirror_unit(world, upath, vs, go_id)
						end
					else
						log_msg("mirror_entity 未知实体类别: " .. tostring(entity_type), "WARN")
						return
					end

					if not unit or not Unit.alive(unit) then
						return
					end
					local upath_data = Unit.get_data(unit, "unit_path")
					self.entity_storage:add(unit, go_id)
					self.entity_manager:add_slaves(unit, upath_data)
					EntityAux.check_interface_cache(unit, upath_data)
					self.entity_manager:set_go_id(unit, go_id, upath_data)
					local lookup = self.network_object_lookup[upath_data]
					local go_type_name = lookup and (entity_type == "level" and lookup.level or (entity_type == "dynamic" and lookup.dynamic or lookup.parented))
						or vs:game_object_type(go_id)
					self.entity_manager:set_go_type(unit, go_type_name)
					self.entity_manager:setup_slaves(unit, nil, go_id, upath_data)
					self.entity_manager:register_remote_entity(unit, go_id, upath_data)
					self:trigger_on_entity_registered(unit, false)
				end
			end

			-- 关卡实体"藏不删"：拦截 _destroy_entity，对关卡实体设 skip_world_destroy=true 并隐藏
			local orig_destroy = esp._destroy_entity
			if raw_type(orig_destroy) == "function" then
				esp._destroy_entity = function(self, unit, skip_world_destroy, destroy_go)
					if not R.active then
						return orig_destroy(self, unit, skip_world_destroy, destroy_go)
					end
					local lid = unit and R.level_unit_to_id[unit]
					if lid then
						-- 注销组件但不 World.destroy_unit，改为隐藏移出视野
						local r1, r2 = orig_destroy(self, unit, true, false)
						hide_level_unit_by_id(lid)
						return r1, r2
					end
					return orig_destroy(self, unit, skip_world_destroy, false)
				end
			end

			-- 拦截回放中非预期的主动创建/销毁实体调用
			local orig_despawn = esp.despawn_entity
			if raw_type(orig_despawn) == "function" then
				esp.despawn_entity = function(self, unit, skip_world_destroy)
					if R.active then
						return
					end
					return orig_despawn(self, unit, skip_world_destroy)
				end
			end
			local orig_create_go = esp.create_entity_game_object
			if raw_type(orig_create_go) == "function" then
				esp.create_entity_game_object = function(self, ...)
					if R.active then return CFG.INVALID_GO_ID end
					return orig_create_go(self, ...)
				end
			end
			local orig_create_lgo = esp.create_level_entity_game_object
			if raw_type(orig_create_lgo) == "function" then
				esp.create_level_entity_game_object = function(self, ...)
					if R.active then return CFG.INVALID_GO_ID end
					return orig_create_lgo(self, ...)
				end
			end
		end

		-- 4. GameObjectFieldsReplicator：已改为回放期按需装卸（见上方 R.install_replay_hooks）

		-- 5. NetworkSessionHandler：接管会话创建、收包驱动、发包与销毁
		local nsh = rawget(_G, "NetworkSessionHandler")
		if raw_type(nsh) == "table" then
			local orig_nsh_init = nsh.init
			if raw_type(orig_nsh_init) == "function" then
				nsh.init = function(self, network_router, event_delegate)
					if not R.active or not R.vsession then
						return orig_nsh_init(self, network_router, event_delegate)
					end
					self.session = R.vsession
					EntityAux.set_network_session(self.session)
					self.event_delegate = event_delegate
					self.network_router = network_router
					self.my_id = (Network and Network.peer_id and Network.peer_id()) or "__local_spectator__"
					self.fatal_error = false
					self.host_error = false
					self.other_peers = {}
					self.state = "pending_client_connect"
					self.pending_timer = 0
					self.remove_peer_policy = NetworkSessionHandler.POLICY_HOST
					self.network_router:set_synchronized_peers(R.vsession:synchronized_peers())
					self.network_router:register(self, "rpc_migrate_game_object")
					R.router = network_router
				end
			end

			local orig_nsh_recv = nsh.update_receive
			if raw_type(orig_nsh_recv) == "function" then
				nsh.update_receive = function(self, dt)
					if not R.active or self.session ~= R.vsession then
						return orig_nsh_recv(self, dt)
					end
					-- 排空真实网络队列到空 receiver，绝不让真实网络包进入回放 StateGame
					if Network and Network.update_receive then
						pcall(Network.update_receive, dt, R.dummy_receiver)
					end
					self.network_router:set_synchronized_peers(R.vsession:synchronized_peers())
					if self.state == "pending_client_connect" then
						self.event_delegate:trigger("on_added_to_session")
						self.state = "connected"
					end
					-- 在 StateGame 中按真实未缩放 dt 推进回放时钟（避免与 StateGame.pre_update 的 speed 缩放二次相乘）
					if R.in_game and R.player and not R.exiting then
						local feed_dt = (raw_type(R.real_dt) == "number" and R.real_dt >= 0) and R.real_dt or dt
						local ok, err = pcall(function()
							if not R.initial_pump_done then
								R.initial_pump_done = true
								R.player:pump_until(0)
							end
							R.player:step(feed_dt)
						end)
						if not ok then
							abort_replay(err)
						end
					end
				end
			end

			local orig_nsh_tx = nsh.update_transmit
			if raw_type(orig_nsh_tx) == "function" then
				nsh.update_transmit = function(self, ...)
					if R.active and self.session == R.vsession then
						return
					end
					return orig_nsh_tx(self, ...)
				end
			end

			local orig_nsh_destroy = nsh.destroy
			if raw_type(orig_nsh_destroy) == "function" then
				nsh.destroy = function(self, ...)
					if R.active and self.session == R.vsession then
						if self.network_router and self.network_router.unregister then
							pcall(self.network_router.unregister, self.network_router, self)
						end
						self.session = nil
						EntityAux.set_network_session(nil)
						return
					end
					return orig_nsh_destroy(self, ...)
				end
			end
		end

		-- 6. NetworkRouter / 7. Unit.level 与 Unit.flow_event：已改为回放期按需装卸（见上方 R.install_replay_hooks）
	end

	-- -------------------------------------------------------------------------
	-- 延迟挂钩游戏层类（NetworkRoom / StateMissionStart / StateGame / StateTransition / Camera / Hotjoin / MissionManager / Hud / Trophy）
	-- -------------------------------------------------------------------------
	local function hook_lobby_class(cls, key)
		if raw_type(cls) ~= "table" or R.hooked[key] then return end
		R.hooked[key] = true

		local function wrap_ret(mname, fn)
			local orig = cls[mname]
			if raw_type(orig) == "function" then
				cls[mname] = function(self, ...)
					if R.lobby_fake then
						return fn(self, ...)
					end
					return orig(self, ...)
				end
			end
		end

		wrap_ret("is_host", function() return false end)
		wrap_ret("is_valid", function() return true end)
		wrap_ret("has_lobby", function() return true end)
		wrap_ret("state", function() return "joined" end)
		wrap_ret("lobby_host", function() return (R.player and R.player.virtual_host_peer) or "__replay_host__" end)
		wrap_ret("host", function() return (R.player and R.player.virtual_host_peer) or "__replay_host__" end)
		wrap_ret("game_session_host", function() return (R.player and R.player.virtual_host_peer) or "__replay_host__" end)
		wrap_ret("members", function()
			local out = {}
			if R.player and R.player.peer_list then
				for i = 1, #R.player.peer_list do
					out[i] = R.player.peer_list[i]
				end
			end
			local mp = (Network and Network.peer_id and Network.peer_id()) or "__local_spectator__"
			out[#out + 1] = mp
			return out
		end)
		wrap_ret("num_members", function()
			return (R.player and R.player.peer_list and (#R.player.peer_list + 1)) or 2
		end)

		local noops = {
			"update", "set_data", "set_filter_value", "update_room_values",
			"make_game_session_host", "clear_game_session_host", "leave", "destroy",
		}
		for i = 1, #noops do
			wrap_ret(noops[i], function() return end)
		end
	end

	local function hook_game_classes()
		hook_lobby_class(rawget(_G, "NetworkRoom"), "NetworkRoom")
		hook_lobby_class(rawget(_G, "NetworkLobby"), "NetworkLobby")

		-- StateTransition：若目标状态为 menu 且处于退出回放阶段，提前解除假大厅让 StateMenu 恢复单人房主
		local st = rawget(_G, "StateTransition")
		if raw_type(st) == "table" and not R.hooked.StateTransition then
			R.hooked.StateTransition = true
			local orig_enter = st.on_enter
			if raw_type(orig_enter) == "function" then
				st.on_enter = function(self, params, ...)
					if R.exiting and raw_type(params) == "table" and params.wanted_state == "menu" then
						cleanup_replay_state(false)
					end
					return orig_enter(self, params, ...)
				end
			end
		end

		-- StateMissionStart：禁止写存档，资源加载完后自动放行进入 StateGame，第 5～8 人名牌排到第二排
		local sms = rawget(_G, "StateMissionStart")
		if raw_type(sms) == "table" and not R.hooked.StateMissionStart then
			R.hooked.StateMissionStart = true
			local orig_save = sms.do_save
			if raw_type(orig_save) == "function" then
				sms.do_save = function(self, ...)
					if R.active then return end
					return orig_save(self, ...)
				end
			end
			local orig_draw_hud = sms.draw_player_hud
			if raw_type(orig_draw_hud) == "function" then
				sms.draw_player_hud = function(self, idx, pinfo, ...)
					if R.active and raw_type(idx) == "number" and idx > CFG.VANILLA_MAX_PLAYERS
						and raw_type(self.gui_manager) == "table" and raw_type(self.gui_manager.begin_layout) == "function" then
						local gm = self.gui_manager
						local orig_bl = gm.begin_layout
						local own_bl = rawget(gm, "begin_layout")
						local rx, ry = CoreUtil.mission_start_card_pos(idx)
						local replaced = false
						gm.begin_layout = function(gself, pos, ...)
							if not replaced then
								replaced = true
								return orig_bl(gself, Vector3(rx, ry, 0), ...)
							end
							return orig_bl(gself, pos, ...)
						end
						local ok_d, r1, r2 = pcall(orig_draw_hud, self, idx, pinfo, ...)
						rawset(gm, "begin_layout", own_bl)
						if not ok_d then
							log_msg("StateMissionStart.draw_player_hud 异常 idx=" .. tostring(idx) .. ": " .. tostring(r1), "WARN")
							return
						end
						return r1, r2
					end
					return orig_draw_hud(self, idx, pinfo, ...)
				end
			end
			local orig_upd = sms.update
			if raw_type(orig_upd) == "function" then
				sms.update = function(self, dt, ...)
					if R.active then
						local ready = true
						if self.generated_level and self.generated_level.has_loaded_resources then
							local ok_g, gres = pcall(self.generated_level.has_loaded_resources, self.generated_level)
							if ok_g and not gres then ready = false end
						end
						if Boot and Boot.package_manager and Boot.package_manager.is_package_online then
							local ok_p, pres = pcall(Boot.package_manager.is_package_online, Boot.package_manager, "resource_packages/mission_common")
							if ok_p and not pres then ready = false end
						end
						if ready then
							self.has_received_mission_start_signal = true
							if raw_type(self.start_timer) == "number" and self.start_timer > CFG.MISSION_START_MAX_WAIT then
								self.start_timer = CFG.MISSION_START_MAX_WAIT
							end
						end
					end
					return orig_upd(self, dt, ...)
				end
			end
		end

		-- StateGame：生命周期、首帧淡入、关卡实体登记、输入/暂停/倍速/退出保护
		local sg = rawget(_G, "StateGame")
		if raw_type(sg) == "table" and not R.hooked.StateGame then
			R.hooked.StateGame = true

			local orig_enter = sg.on_enter
			if raw_type(orig_enter) == "function" then
				sg.on_enter = function(self, params, ...)
					local r1, r2 = orig_enter(self, params, ...)
					if R.active then
						local ok, err = pcall(function()
							R.state_game = self
							R.router = self.network_router
							R.spawner = self.entity_spawner
							R.in_game = true
							R.has_faded_in = false
							R.snapped_first_char = false
							R.cam_follow_av = nil
							R.cam_snap_pending = true
							R.shared_cam_dist = nil
							R.shared_cam_submode = nil
							R.logged_cam_follow_fix = false
							R.logged_cam_follow_mul = false
							R.light_on = false
							R.hud_hidden = false
							R.hud_was_hidden_by_us = false
							R.logged_light_err = false
							R.chat_open = false
							R.logged_chat_seek_err = false
							R.fade_in_timer = 0
							R.real_dt = 0
							R.post_seek_nudge_frames = 0
							R.post_seek_dead_nudge = 0
							R.suppress_death_fx = false
							R.suppress_obj_banner_frames = 0
							R.initial_pump_done = false
							R.solo_lives_snap_pending = true
							R.solo_lives_scan_synced = false
							R.logged_solo_lives_diag = false
							R.solo_lives_diag_frames = 0
							R.audio_paused = false
							R.sim_dt = 0
							capture_level_units(self.entity_spawner)
							-- 启动战斗强度与单向关卡物件分帧扫描器（先给首帧预算，未完则每帧继续）
							if R.scanner then
								pcall(R.scanner.close, R.scanner)
								R.scanner = nil
							end
							R.scanner_applied = false
							if R.nrec then
								local sc, serr = IntensityScanner.from_nrec(R.nrec, R.level_obj_meta)
								if sc then
									R.scanner = sc
									BarUI.tick_scanner(CFG.SCAN_INIT_BUDGET_SEC)
								else
									log_msg("创建强度扫描器失败: " .. tostring(serr), "WARN")
								end
							end
							BarUI.on_enter_game()
							ensure_keys_resolved()
							log_msg("已进入回放 StateGame，等待首帧同步并开始喂数据", "INFO")
						end)
						if not ok then abort_replay(err) end
					end
					return r1, r2
				end
			end

			local orig_exit = sg.on_exit
			if raw_type(orig_exit) == "function" then
				sg.on_exit = function(self, ...)
					local was_replay = R.active and (R.state_game == self)
					local r1, r2 = orig_exit(self, ...)
					if was_replay then
						cleanup_replay_state(R.exiting)
					end
					return r1, r2
				end
			end

			local orig_added = sg.on_added_to_session
			if raw_type(orig_added) == "function" then
				sg.on_added_to_session = function(self, ...)
					if R.active then
						-- 0 本地玩家：不发 rpc_add_local_player_request，直接进入 ingame 观战态
						self.game_state = "ingame"
						return
					end
					return orig_added(self, ...)
				end
			end

			local orig_pre = sg.pre_update
			if raw_type(orig_pre) == "function" then
				sg.pre_update = function(self, dt, ...)
					if R.active and R.in_game and R.state_game == self then
						R.real_dt = raw_type(dt) == "number" and dt or 0
						R.frame_no = (R.frame_no or 0) + 1
						local ok_i, err_i = pcall(function()
							handle_replay_keyboard()
							local now = os.clock()
							if now - R.last_cmd_poll >= CFG.CMD_POLL_INTERVAL then
								R.last_cmd_poll = now
								poll_command_file()
							end
						end)
						if not ok_i then abort_replay(err_i) end

						-- 暂停时组件模拟 dt=0 定格画面（Seek 后保留短步进刷新新实体与尸体倒地姿势），倍速时与 ReplayPlayer:step 统一先钳制 MAX_FRAME_DT 再缩放
						local base_dt = raw_type(dt) == "number" and mmin(dt, CFG.MAX_FRAME_DT) or 0
						local sim_dt = base_dt
						if R.player then
							if R.player.paused then
								if R.post_seek_dead_nudge > 0 then
									sim_dt = CFG.DEAD_SEEK_NUDGE_DT
								elseif R.post_seek_nudge_frames > 0 then
									sim_dt = 0.001 -- 【暂定】暂停态 Seek 后的微步进 dt
								else
									sim_dt = 0
								end
							else
								sim_dt = base_dt * R.player.speed
							end
						end
						R.sim_dt = sim_dt
						return orig_pre(self, sim_dt, ...)
					end
					return orig_pre(self, dt, ...)
				end
			end

			local orig_upd = sg.update
			if raw_type(orig_upd) == "function" then
				sg.update = function(self, dt, ...)
					if R.active and R.in_game and R.state_game == self then
						-- 0 本地玩家不会触发原版 on_entity_spawned 淡入，这里主动淡入防黑屏
						if not R.has_faded_in then
							R.fade_in_timer = R.fade_in_timer + (raw_type(dt) == "number" and dt or 0)
							local x, y = get_preferred_camera_pos(R.player and R.player.last_camera_pos)
							if x or R.fade_in_timer >= 0.25 then
								R.has_faded_in = true
								self.has_faded_in = true
								if x then R.snapped_first_char = true end
								snap_camera_now(R.player and R.player.last_camera_pos)
								if self.fade_manager then
									self.fade_manager:fade_in(CFG.FADE_IN_DURATION)
								end
								BarUI.detect_locale_only()
								BarUI.show_toast(
									R.ui.is_chinese
										and "点角色状态栏/WASD跟随 · V切公共视角 · Tab藏界面 · L开灯 · 双击ESC退出"
										or "Click HUD/WASD: Follow | V: Shared | Tab: HUD | L: Light | 2x ESC: Exit",
									CFG.START_HINT_SEC
								)
								log_msg("观战首帧淡入已触发", "INFO")
							end
						elseif not R.snapped_first_char then
							-- 客机热加入录像前几百毫秒尚无实体，首名角色同步出现后立即对齐镜头避免从原点横扫地图
							local x, _y = get_preferred_camera_pos(nil)
							if x then
								R.snapped_first_char = true
								snap_camera_now(nil)
								log_msg("首名角色同步就绪，已自动对齐观战镜头", "INFO")
							end
						end
						-- 防止任何原版逻辑把 wants_exit 置真踢去结算页
						self.wants_exit = false
						local ok_rel, err_rel = pcall(replay_release_waiting_objectives)
						if not ok_rel and not R.logged_objective_release_err then
							R.logged_objective_release_err = true
							log_msg("补发任务物件同步信号出错: " .. tostring(err_rel), "WARN")
						end
						-- 拖进度时按活的建的已死敌人：过几帧把真实血量推给游戏，原版按"刚被打死"倒地
						if R.pending_kills then
							local pk = R.pending_kills
							pk.frames = pk.frames - 1
							if pk.frames <= 0 then
								R.pending_kills = nil
								local ok_k, err_k = pcall(function()
									local es = self.entity_storage
									R.dead_watch = { t0 = os.clock(), units = {} }
									for _, k in ipairs(pk.list) do
										-- 中途又拖过进度、对象已不是这只就跳过
										local o = R.vsession and R.vsession.objects[k.go_id]
										if o and o.fields.hitpoints == CFG.SEEK_ALIVE_HP_SENTINEL then
											R.vsession:replay_update(k.go_id, { { "hitpoints", k.hp } })
											local u = es and es:unit(k.go_id)
											if u and Unit.alive(u) and #R.dead_watch.units < 4 then
												R.dead_watch.units[#R.dead_watch.units + 1] = { unit = u, gid = k.go_id, z0 = Unit.world_position(u, 0).z }
											end
										end
									end
									R.suppress_death_fx = false -- 不静音：on_dead 照原版走，先保证倒地真的生效（代价：会响死亡声、冒血花）
									R.post_seek_dead_nudge = mmax(R.post_seek_dead_nudge or 0, CFG.DEFERRED_KILL_NUDGE_FRAMES)
									local seek_no = R.player and R.player.stats and R.player.stats.seeks or 0
									log_msg(sformat("Seek 后补杀已死敌人: 第%d次 %d 只（先按活的建，再推真实血量）", seek_no, #pk.list), "INFO")
								end)
								if not ok_k then log_msg("补杀已死敌人出错: " .. tostring(err_k), "WARN") end
							end
						end
						local base_dt = raw_type(dt) == "number" and mmin(dt, CFG.MAX_FRAME_DT) or 0
						local sim_dt = base_dt
						if R.player then
							if R.player.paused then
								if R.post_seek_dead_nudge > 0 then
									sim_dt = CFG.DEAD_SEEK_NUDGE_DT
								elseif R.post_seek_nudge_frames > 0 then
									sim_dt = 0.001
								else
									sim_dt = 0
								end
							else
								sim_dt = base_dt * R.player.speed
							end
						end
						R.sim_dt = sim_dt
						if raw_type(R.sync_replay_audio_pause) == "function" then
							R.sync_replay_audio_pause(self)
						end
						if raw_type(R.sync_solo_extra_lives) == "function" then
							R.sync_solo_extra_lives(self.hud, self.players)
						end
						-- 同步全局 REAL_TIME_DT 到 sim_dt：根治静电力场/火焰地面/撤离信标/战备冷却/防守目标在暂停与变速下走真时间的问题（pcall 保底无条件还原）
						local saved_rtdt = _G.REAL_TIME_DT
						_G.REAL_TIME_DT = sim_dt
						local ok_u, r1, r2 = pcall(orig_upd, self, sim_dt, ...)
						_G.REAL_TIME_DT = saved_rtdt
						if not ok_u then
							error(r1, 0)
						end
						-- 诊断：拖进度新建的死虫 1 秒后是什么状态（2026-11-27 用户报站着不动 + 出场特效）
						if R.dead_watch and os.clock() - R.dead_watch.t0 > 1.0 then
							local dw = R.dead_watch
							R.dead_watch = nil
							pcall(function()
								for _, w in ipairs(dw.units) do
									local u = w.unit
									if u and Unit.alive(u) then
										local est = EntityAux.state(u, "enemy")
										local hst = EntityAux.state(u, "health")
										local anim = ""
										if Unit.animation_get_state then
											local okA, s1, s2, s3, s4 = pcall(Unit.animation_get_state, u)
											anim = okA and table.concat({ tostring(s1), tostring(s2), tostring(s3), tostring(s4) }, ",") or "err"
										end
										log_msg(sformat("死虫诊断 gid=%s was_dead=%s is_dead=%s 出场=%s 可见=%s z %.2f->%.2f 动画=%s",
											tostring(w.gid), tostring(est and est.was_dead), tostring(hst and hst.is_dead),
											tostring(est and est.spawn_event), tostring(Unit.is_visible and Unit.is_visible(u)),
											w.z0 or 0, Unit.world_position(u, 0).z, anim), "INFO")
									else
										log_msg("死虫诊断 gid=" .. tostring(w.gid) .. " 单位已不在", "INFO")
									end
								end
							end)
						end
						-- 兜底：Hud.update 这一帧没画到进度条时，从这里画（实测 Hud 路径没出图）
						if R.ui.drawn_frame ~= R.frame_no then
							local ok_b, err_b = pcall(BarUI.update_and_draw, self.hud, "state_game")
							if not ok_b then bar_diag_once("sg_err", "StateGame 路径出错: " .. tostring(err_b)) end
						end
						-- 帧末递减 Seek 后置微步进并在结束后关闭死亡音效/血花静音保护
						if R.post_seek_dead_nudge > 0 then
							R.post_seek_dead_nudge = R.post_seek_dead_nudge - 1
						end
						if R.post_seek_nudge_frames > 0 then
							R.post_seek_nudge_frames = R.post_seek_nudge_frames - 1
						end
						if R.suppress_death_fx and R.post_seek_dead_nudge <= 0 and R.post_seek_nudge_frames <= 0 then
							R.suppress_death_fx = false
						end
						if R.suppress_obj_banner_frames > 0 and (not (R.player and R.player.paused) or R.post_seek_nudge_frames <= 0) then
							R.suppress_obj_banner_frames = R.suppress_obj_banner_frames - 1
						end
						return r1, r2
					end
					return orig_upd(self, dt, ...)
				end
			end

			-- 拦截原版局内输入，避免按键触发本地热加入
			local orig_input = sg.handle_input
			if raw_type(orig_input) == "function" then
				sg.handle_input = function(self, ...)
					if R.active then return end
					return orig_input(self, ...)
				end
			end

			-- 拦截关卡实体删除 RPC：改走藏不删
			local orig_del_lvl = sg.rpc_sync_deleted_level_entity
			if raw_type(orig_del_lvl) == "function" then
				sg.rpc_sync_deleted_level_entity = function(self, sender, lid)
					if R.active then
						if raw_type(lid) == "number" then
							hide_level_unit_by_id(lid)
						end
						return
					end
					return orig_del_lvl(self, sender, lid)
				end
			end

			-- 拦截遥测、存档、赞踩、断线踢出和任务结算退出
			local block_sg = {
				"send_mission_end_telemetry", "send_leave_telemetry", "rpc_on_standing_change",
				"rpc_on_mission_done", "on_lobby_connection_lost", "on_network_fatal_error",
				"on_network_host_error", "on_removed_from_session",
			}
			for i = 1, #block_sg do
				local mname = block_sg[i]
				local orig = sg[mname]
				if raw_type(orig) == "function" then
					sg[mname] = function(self, ...)
						if R.active then return end
						return orig(self, ...)
					end
				end
			end
		end

		-- HotjoinManager：回放中禁止显示"按 X 加入"提示
		local hjm = rawget(_G, "HotjoinManager")
		if raw_type(hjm) == "table" and not R.hooked.HotjoinManager then
			R.hooked.HotjoinManager = true
			local orig_can = hjm.can_pad_join
			if raw_type(orig_can) == "function" then
				hjm.can_pad_join = function(self, ...)
					if R.active then return false end
					return orig_can(self, ...)
				end
			end
		end

		-- MissionManager：Seek 瞬间及落地首帧静默完成横幅，避免一口气弹出多个任务完成动画与音效
		local mm = rawget(_G, "MissionManager")
		if raw_type(mm) == "table" and not R.hooked.MissionManager then
			R.hooked.MissionManager = true
			local orig_show = mm.show_objective_completed
			if raw_type(orig_show) == "function" then
				mm.show_objective_completed = function(self, ...)
					if R.active and R.player and (R.player.is_seeking or (R.suppress_obj_banner_frames or 0) > 0) then
						return
					end
					return orig_show(self, ...)
				end
			end
			-- 2026-12-14 纵深防崩：原版 MissionManager.draw_objective_found 直接比较 `self.objective_found_timer <= 0` 不判 nil
			local orig_draw_found = mm.draw_objective_found
			if raw_type(orig_draw_found) == "function" then
				mm.draw_objective_found = function(self, hd_gui, dt)
					if raw_type(self) == "table" and raw_type(self.objective_found_timer) ~= "number" then
						self.objective_found_timer = 0
					end
					return orig_draw_found(self, hd_gui, dt)
				end
			end
		end

		-- CameraManager：回放中主动切 follow（绕开 StateGame.on_enter 置 static 且本地 0 玩家不触发 camera_target 激活）、
		-- 单人/ALL 模式构造 targets、换人/复活/Seek 后用 interp=1/dt 一帧到位，常规跟随用原版平滑度（REPLAY_CAM_FOLLOW_MUL = 1）
		local cm = rawget(_G, "CameraManager")
		if raw_type(cm) == "table" and not R.hooked.CameraManager then
			R.hooked.CameraManager = true
			local orig_cam_upd = cm.update
			local function paused_no_shakes() return false end
			if raw_type(orig_cam_upd) == "function" then
				cm.update = function(self, dt, ...)
					if not (R.active and R.in_game) then
						return orig_cam_upd(self, dt, ...)
					end
					local is_paused = R.player and R.player.paused == true
					-- 2026-11-27 用户要：暂停时只停时间，镜头照常跟随（拖进度条/换人后镜头跟过去）
					if is_paused and raw_type(R.real_dt) == "number" and R.real_dt > 0 then
						dt = R.real_dt
					end
					-- 钳制传入原版 CameraManager 的 dt <= 0.1，防高倍速/卡顿帧触发边界修正 dt*8 > 1 振荡甩飞
					if raw_type(dt) == "number" and dt > 0.1 then
						dt = 0.1
					end
					if raw_type(self.targets) ~= "table" then
						return orig_cam_upd(self, dt, ...)
					end

					local saved_targets = self.targets
					local next_targets = {}
					local has_target = false
					local want_snap = false
					local want_dist = nil

					if R.cam_mode >= 1 and R.cam_mode <= CFG.MP8_MAX_PLAYERS then
						local focus_u = find_player_camera_unit_by_slot(R.cam_mode)
						if focus_u and Unit.alive(focus_u) then
							-- 首次锁定 / 显式切人或 Seek / 远距复活（>8m）才一帧硬切；同槽位近距上下载具/机甲保留原版柔和过渡
							if R.cam_snap_pending or R.cam_follow_av == nil then
								R.cam_follow_av = focus_u
								R.cam_snap_pending = true
								want_snap = true
							elseif focus_u ~= R.cam_follow_av then
								local old_u = R.cam_follow_av
								local ox, oy = safe_unit_xy(old_u)
								local nx, ny = safe_unit_xy(focus_u)
								R.cam_follow_av = focus_u
								if not (ox and oy and nx and ny) or ((nx - ox) * (nx - ox) + (ny - oy) * (ny - oy)) > 64 then
									R.cam_snap_pending = true
									want_snap = true
								end
							end
							-- 过滤 CameraCTRL peer_modes 写入的倒车暗号，避免单人跟随反向抖动
							next_targets = { [focus_u] = sanitize_target_props(saved_targets[focus_u]) }
							has_target = true
						else
							-- 跟着的人阵亡或暂未出生：清空 targets 原地等待（不跳去全队），等他有身体时再直接到位
							next_targets = {}
							has_target = false
						end
					else
						-- 公共视角（cam_mode == 0）：
						--   1) 原版同屏 / 部分分屏：复用原版 saved_targets（camera_target.active==true 的队友、载具、空投、撤离机）
						--   2) 全员分屏（saved_targets 为空）：优先锚定录像拥有者 / 1号位，近距队友自动同屏并轻度拉高镜头；全员分散按原逻辑跟锚点
						local vt = {}
						for u, props in pairs(saved_targets) do
							if not CoreUtil.is_peer_mode_wire(props) then
								local x, y = safe_unit_xy(u)
								if x and y then
									vt[#vt + 1] = { unit = u, x = x, y = y, props = props }
								end
							end
						end
						local lu = collect_live_player_units(saved_targets)
						local anchor = (R.default_cam_slot and R.default_cam_slot >= 1) and R.default_cam_slot or 1
						local plan = CoreUtil.compute_shared_cam_plan(vt, lu, anchor)
						if plan and #plan.targets > 0 then
							for i = 1, #plan.targets do
								local item = plan.targets[i]
								next_targets[item.unit] = sanitize_target_props(item.props)
							end
							has_target = true
							want_dist = plan.want_dist
							if R.shared_cam_submode ~= plan.mode then
								R.shared_cam_submode = plan.mode
								log_msg(sformat("公共视角策略 -> %s (targets=%d, span=%.1fm, dist=%s)",
									tostring(plan.mode), #plan.targets, plan.span or 0, tostring(want_dist or "vanilla")), "INFO")
							end
							if R.cam_snap_pending then
								want_snap = true
							end
						else
							next_targets = {}
							has_target = false
						end
					end

					-- 进 StateGame 时原版把镜头设成 "static"（state_game.lua:688/719），仅在本地角色/特定战备激活 camera_target 时切回 "follow"；
					-- 回放中本地 0 玩家，这里在真有身体可跟（单人或公共模式）时主动切回 "follow"。
					-- 没有身体时不切：follow 且 0 个目标时原版不更新朝向（camera_manager.lua 只在有目标或 static 分支里算 rotation），
					-- 开场第一个身体出现前若已切 follow，镜头会保持 init 时的单位朝向（看向地平线）；保持 static 则朝向正确、位置不动。
					if has_target and self.state ~= "follow" and raw_type(self.set_state) == "function" then
						local old_st = self.state
						local ok_st, err_st = pcall(self.set_state, self, "follow")
						if ok_st then
							if not R.logged_cam_follow_fix then
								R.logged_cam_follow_fix = true
								log_msg("回放镜头已从 " .. tostring(old_st) .. " 切回 follow，当前目标=" .. tostring(R.cam_label), "INFO")
							end
						elseif not R.logged_cam_follow_fix then
							R.logged_cam_follow_fix = true
							log_msg("回放镜头切 follow 失败: " .. tostring(err_st), "WARN")
						end
					end

					local saved_interp = self.follow_position_interp
					local saved_min_dist = self.min_follow_distance
					local saved_max_dist = self.max_follow_distance
					local call_dt = raw_type(dt) == "number" and dt or 0

					-- 公共视角动态拉远平滑：非拉远态平滑回落至原版距离，避免高度突跳
					local base_dist = raw_type(saved_min_dist) == "number" and saved_min_dist or CFG.SHARED_ZOOM_BASE_DIST
					local target_dist = (R.cam_mode == 0 and raw_type(want_dist) == "number") and want_dist or base_dist
					if R.cam_mode ~= 0 or want_snap then
						R.shared_cam_dist = target_dist
					else
						local cur_d = raw_type(R.shared_cam_dist) == "number" and R.shared_cam_dist or base_dist
						if call_dt > 0 then
							local alpha = mmin(1, call_dt * CFG.SHARED_ZOOM_INTERP)
							cur_d = cur_d + (target_dist - cur_d) * alpha
						end
						if abs(cur_d - target_dist) < 0.05 then cur_d = target_dist end
						R.shared_cam_dist = cur_d
					end
					if R.cam_mode == 0 and raw_type(R.shared_cam_dist) == "number" and abs(R.shared_cam_dist - base_dist) > 0.05 then
						self.min_follow_distance = R.shared_cam_dist
						self.max_follow_distance = R.shared_cam_dist
					end

					if has_target and want_snap and call_dt > 0 then
						local eff_dt = mmax(CFG.CAM_SNAP_MIN_DT, call_dt)
						self.follow_position_interp = 1 / eff_dt
						if call_dt >= CFG.CAM_SNAP_MIN_DT then
							R.cam_snap_pending = false
						end
					elseif raw_type(saved_interp) == "number" then
						self.follow_position_interp = saved_interp * CFG.REPLAY_CAM_FOLLOW_MUL
						if has_target and not R.logged_cam_follow_mul then
							R.logged_cam_follow_mul = true
							log_msg(sformat("回放镜头跟随倍率已生效: interp %.2f -> %.2f (x%g)",
								saved_interp, self.follow_position_interp, CFG.REPLAY_CAM_FOLLOW_MUL), "INFO")
						end
					end

					-- 暂停期间定格镜头震动（避免 camera_shaker 借用 real_dt 在暂停中继续把震动播完）
					local csh = is_paused and raw_type(self.camera_shaker) == "table" and self.camera_shaker or nil
					local saved_has_shakes = csh and csh.has_shakes or nil
					if csh and raw_type(saved_has_shakes) == "function" then
						csh.has_shakes = paused_no_shakes
					end
					self.targets = next_targets
					local ok, r1, r2 = pcall(orig_cam_upd, self, dt, ...)
					if csh and raw_type(saved_has_shakes) == "function" then
						csh.has_shakes = saved_has_shakes
					end
					self.targets = saved_targets
					self.follow_position_interp = saved_interp
					self.min_follow_distance = saved_min_dist
					self.max_follow_distance = saved_max_dist
					if ok then return r1, r2 end
					if not R.logged_cam_upd_err then
						R.logged_cam_upd_err = true
						log_msg("回放 CameraManager.update 异常: " .. tostring(r1), "WARN")
					end
					return orig_cam_upd(self, dt, ...)
				end
			end
		end

		-- 暂停音频边沿同步 + Seek 全面清扫器（仅在暂停状态切换或 Seek 单次触发，正常播放零每帧开销）
		if raw_type(R.sync_replay_audio_pause) ~= "function" then
			R.sync_replay_audio_pause = function(sg)
				local want_paused = (R.player and R.player.paused == true) and true or false
				if R.audio_paused == want_paused then return end
				R.audio_paused = want_paused
				local tw = sg and sg.world_proxy and sg.world_proxy.get_timpani_world and sg.world_proxy:get_timpani_world()
				if not (tw and TimpaniWorld) then return end
				if want_paused then
					if raw_type(TimpaniWorld.pause_all) == "function" then
						pcall(TimpaniWorld.pause_all, tw, 0.05)
					end
				else
					if raw_type(TimpaniWorld.resume_all) == "function" then
						pcall(TimpaniWorld.resume_all, tw, 0.05)
					end
				end
			end
		end

		if raw_type(R.seek_clean) ~= "table" then
			local function safe_destroy_particle(world, pid)
				if pid and world and World and World.destroy_particles then
					if raw_type(World.are_particles_playing) == "function" then
						local ok_p, playing = pcall(World.are_particles_playing, world, pid)
						if ok_p and not playing then
							return
						end
					end
					pcall(World.destroy_particles, world, pid)
				end
			end
			local function safe_destroy_unit(world, u)
				if u and world and World and World.destroy_unit and Unit and Unit.alive and Unit.alive(u) then
					pcall(World.destroy_unit, world, u)
				end
			end
			local function safe_flow(u, ev)
				if u and Unit and Unit.alive and Unit.alive(u) and Unit.flow_event then
					pcall(Unit.flow_event, u, ev)
				end
			end
			local function get_slaves(em, name)
				if not (em and em.get_slave_entities) then return nil end
				local ok, sl = pcall(em.get_slave_entities, em, name)
				return (ok and raw_type(sl) == "table") and sl or nil
			end
			local function clear_tbl(t)
				if raw_type(t) ~= "table" then return end
				for k in pairs(t) do t[k] = nil end
			end
			R.seek_clean = {
				prepare = function(sg)
					if not sg then return end
					local wp = sg.world_proxy
					local world = wp and wp.get_world and wp:get_world()
					local tw = wp and wp.get_timpani_world and wp:get_timpani_world()
					local em = sg.entity_manager

					-- 1) 音频全清 + AudioStateMachine 安全复位到 ambient（防循环机枪/喷火/引擎/警报卡音 &防 music_action 断言崩）
					if tw and TimpaniWorld and raw_type(TimpaniWorld.stop_all) == "function" then
						pcall(TimpaniWorld.stop_all, tw)
					end
					local asm = sg.audio_state_machine
					if raw_type(asm) == "table" then
						asm.current_state = "ambient"
						asm.next_state = nil
						asm.music_action = nil
						asm.music_action_name = nil
						asm.music_threat = nil
						asm.fade_time = nil
						asm.fade_out_music_time = nil
						asm.fade_out_music_timer = nil
						asm.fade_out_music_multiplier = 0
						asm.time_without_encounter = 0
						asm.stinger_cooldown_timer = nil
					end

					-- 2) 敌怪（shoot_event / 坦克红线 shoot_particle / 喷火 flame_particle / 方尖碑光墙 shield_wall）
					local enemies = get_slaves(em, "enemy")
					if enemies then
						for u, ext in pairs(enemies) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.shoot_event then
									safe_flow(u, "fire_stop")
									st.shoot_event = nil
									if st.aim_time_variable and u and Unit and Unit.alive and Unit.alive(u) and Unit.animation_set_variable then
										pcall(Unit.animation_set_variable, u, st.aim_time_variable, 1)
									end
								end
								if st.shoot_particle then
									safe_destroy_particle(world, st.shoot_particle)
									st.shoot_particle = nil
								end
								if st.flame_particle then
									safe_destroy_particle(world, st.flame_particle)
									st.flame_particle = nil
								end
								if raw_type(st.shield_wall) == "table" then
									for i = 1, #st.shield_wall do
										safe_destroy_unit(world, st.shield_wall[i])
									end
									st.shield_wall = nil
								end
							end
						end
					end

					-- 3) Boss 挂载弹幕（pattern_shooter_attachment）：同步停止挂载武器 firing_auto 防 Boss 机枪 Seek 后卡开火
					local psa = get_slaves(em, "pattern_shooter_attachment")
					if psa then
						for u, ext in pairs(psa) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.shoot_event then
								if st.shoot_event.is_firing and EntityAux and EntityAux.queue_command_interface then
									pcall(EntityAux.queue_command_interface, u, "weapon", "firing_auto", false)
								end
								safe_flow(u, "fire_stop")
								st.shoot_event = nil
							end
						end
					end

					-- 4) 静电力场/火焰/毒雾/岩浆区域（无 remove_slave：清理 physics_actor 物理球 + 停场音效）
					--    2026-12-16 闪退修复：原版 SpawnAreaEffectComponent.update_slaves 在区域结束时调
					--    PhysicsWorld.destroy 后未清 st.physics_actor，留下悬空 C++ PxRigidActor*；
					--    仅当 st.field_was_active 为真时才允许销毁，否则仅清 nil，杜绝 PhysX Double-Free 硬闪退！
					local sae = get_slaves(em, "spawn_area_effect")
					if sae then
						for u, ext in pairs(sae) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.field_was_active then
									if st.physics_actor and st.physics_world and PhysicsWorld and PhysicsWorld.destroy then
										pcall(PhysicsWorld.destroy, st.physics_world, st.physics_actor)
									end
									st.physics_actor = nil
									safe_flow(u, "on_field_stop")
									st.field_was_active = false
								elseif st.physics_actor ~= nil then
									st.physics_actor = nil
								end
							end
						end
					end

					-- 5) 撤离停机坪（倒带销毁孤儿 shuttle_01 撤离艇并重置状态）
					local elz = get_slaves(em, "objective_extract_lz")
					if elz then
						for _, ext in pairs(elz) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.shuttle then
									safe_destroy_unit(world, st.shuttle)
									st.shuttle = nil
								end
								st.shuttle_state_old = 0
								st.remove_shuttle_timer = nil
								st.player_boarding_timer = 0
							end
						end
					end
					local cmgr = sg.component_manager
					local elz_comp = cmgr and cmgr.components and cmgr.components.objective_extract_lz
					if raw_type(elz_comp) == "table" then
						elz_comp.show_shuttle_incoming_timer = nil
						clear_tbl(elz_comp.extracted_units)
					end

					-- 6) 空投仓地面阴影（hellpod）与轨道激光/磁轨炮子单位（targeted_strike）
					local hpods = get_slaves(em, "hellpod")
					if hpods then
						for _, ext in pairs(hpods) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.shadow_decal_unit then
								safe_destroy_unit(world, st.shadow_decal_unit)
								st.shadow_decal_unit = nil
							end
						end
					end
					local tstrikes = get_slaves(em, "targeted_strike")
					if tstrikes then
						for _, ext in pairs(tstrikes) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and raw_type(st.strike_units) == "table" then
								for i = 1, #st.strike_units do
									local su = st.strike_units[i]
									if raw_type(su) == "table" and su.unit then
										safe_destroy_unit(world, su.unit)
										su.unit = nil
									end
								end
								clear_tbl(st.strike_units)
							end
						end
					end
					-- 6b) 火力覆盖（artillery）裸生成的在飞炮弹
					if raw_type(R.replay_artillery_units) == "table" then
						for i = 1, #R.replay_artillery_units do
							safe_destroy_unit(world, R.replay_artillery_units[i])
							R.replay_artillery_units[i] = nil
						end
					end

					-- 7) 炮塔 / 火箭炮塔 / 特斯拉塔 / 扫射机停音与防倒带锁死
					local turret_names = { "turret", "launcher_turret" }
					for ti = 1, #turret_names do
						local tsl = get_slaves(em, turret_names[ti])
						if tsl then
							for u, ext in pairs(tsl) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" then
									if st.is_firing then
										safe_flow(u, "fire_end")
										st.is_firing = false
									end
									st.out_of_ammo = false
									st.was_time_to_die = false
									st.last_rounds_remaining = nil
								end
							end
						end
					end
					local teslas = get_slaves(em, "tesla")
					if teslas then
						for u, ext in pairs(teslas) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								safe_flow(u, "on_charge_stop")
								st.was_dead = false
							end
						end
					end
					local strafes = get_slaves(em, "strafingrun")
					if strafes then
						for u in pairs(strafes) do
							safe_flow(u, "fire_end")
						end
					end

					-- 8) 武器从机粒子与循环音效清扫（光束/电弧/实弹/发射器/喷火/治疗枪）
					local beams = get_slaves(em, "beamweapon")
					if beams then
						for u, ext in pairs(beams) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if raw_type(st.laserbeam_particles) == "table" then
									for k, pid in pairs(st.laserbeam_particles) do
										safe_destroy_particle(world, pid)
										st.laserbeam_particles[k] = nil
									end
								end
								if st.was_firing then safe_flow(u, "fire_end") end
								if st.overheat_warning then safe_flow(u, "overheat_warning_stop") end
								if st.overheat_warning_critical then safe_flow(u, "overheat_warning_critical_stop") end
								st.was_firing = false
								st.was_overheated = false
								st.overheat_warning = false
								st.overheat_warning_critical = false
								st.reload_time = -1
								st.reload_abort = false
								st.disabled_timer = 0
								st.last_heat = 0
							end
						end
					end
					local arcs = get_slaves(em, "arcweapon")
					if arcs then
						for u, ext in pairs(arcs) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.was_firing then safe_flow(u, "fire_end") end
								safe_flow(u, "charging_stop")
								if st.overheat_warning then safe_flow(u, "overheat_warning_stop") end
								if st.overheat_warning_critical then safe_flow(u, "overheat_warning_critical_stop") end
								st.was_firing = false
								st.is_charging = false
								st.overheat_warning = false
								st.overheat_warning_critical = false
							end
						end
					end
					local loop_weps = { "firearm", "launcher" }
					for wi = 1, #loop_weps do
						local wn = loop_weps[wi]
						local wsl = get_slaves(em, wn)
						if wsl then
							for u, ext in pairs(wsl) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" then
									if st.was_firing then
										safe_flow(u, "fire_end")
										st.was_firing = false
									end
									if wn == "firearm" then
										st.spread_shots_fired = 0
										st.fire_timer = 0
										st.firing_single = false
										clear_tbl(st.shot_id_has_hit)
									end
								end
							end
						end
					end
					local flames = get_slaves(em, "flameweapon")
					if flames then
						for u, ext in pairs(flames) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.flame_particle then
									if world and World and World.stop_spawning_particles then
										pcall(World.stop_spawning_particles, world, st.flame_particle)
									end
									safe_destroy_particle(world, st.flame_particle)
									st.flame_particle = nil
								end
								if st.was_firing then
									safe_flow(u, "fire_end")
									st.was_firing = false
								end
								st.ammowarning_active = false
								if raw_type(st.weapon_info) == "table" and raw_type(st.weapon_info.min_range) == "number" then
									st.range = st.weapon_info.min_range
								end
							end
						end
					end
					local heals = get_slaves(em, "healbeam")
					if heals then
						for u, ext in pairs(heals) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if raw_type(st.target_particles) == "table" then
									for k, pid in pairs(st.target_particles) do
										safe_destroy_particle(world, pid)
										st.target_particles[k] = nil
									end
								end
								if st.was_firing then
									safe_flow(u, "fire_end")
									st.was_firing = false
								end
								st.heal_timer = 0
							end
						end
					end

					-- 9) 状态特效 / 传送盾 / 炸药地雷复用复位
					local stats = get_slaves(em, "status")
					if stats then
						for _, ext in pairs(stats) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if raw_type(st.particle_effects) == "table" then
									for k, pid in pairs(st.particle_effects) do
										safe_destroy_particle(world, pid)
										st.particle_effects[k] = nil
									end
								end
								st.old_enabled_elements = 0
							end
						end
					end
					local tshields = get_slaves(em, "teleport_shield")
					if tshields then
						for _, ext in pairs(tshields) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.teleport_shield_idle then
								safe_destroy_particle(world, st.teleport_shield_idle)
								st.teleport_shield_idle = nil
							end
						end
					end
					local exp_names = { "explosive", "mine" }
					for ei = 1, #exp_names do
						local esl = get_slaves(em, exp_names[ei])
						if esl then
							for u, ext in pairs(esl) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" then
									if st.has_exploded and u and Unit and Unit.alive and Unit.alive(u) and Unit.set_unit_visibility then
										pcall(Unit.set_unit_visibility, u, true)
									end
									st.has_exploded = false
									st.has_started_decay = false
								end
							end
						end
					end

					-- 10) 潜兵座舱解绑（防上下车穿图插值/换车错绑）、激光瞄准器、语音气泡
					local chars = get_slaves(em, "character")
					if chars then
						for u, ext in pairs(chars) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.is_seated and world and World and World.unlink_unit and u and Unit and Unit.alive and Unit.alive(u) then
									pcall(World.unlink_unit, world, u)
								end
								st.is_seated = false
								st.seat_info = nil
								st.enter_vehicle_interpolation = nil
								st.exit_vehicle_interpolation = nil
							end
						end
					end
					local invs = get_slaves(em, "inventory")
					if invs then
						for _, ext in pairs(invs) do
							local st = raw_type(ext) == "table" and ext.state
							local pc = raw_type(st) == "table" and st.perk_context
							if raw_type(pc) == "table" then
								if raw_type(pc.laser_hit_point) == "table" then
									pc.laser_hit_point.x = nil
									pc.laser_hit_point.y = nil
									pc.laser_hit_point.z = nil
								end
								if pc.laser_sight_particle then
									if pc.is_enabled then
										safe_destroy_particle(world, pc.laser_sight_particle)
									end
									pc.laser_sight_particle = nil
								end
								-- wielder_is_dead / wielder_is_seated 留到 finish 按角色目标态同步，防 perk_settings.lua:84,92 传 nil 给 World.destroy_particles 崩溃
								pc.was_aiming = false
								pc.is_enabled = false
							end
						end
					end
					local equips = get_slaves(em, "equipment")
					if equips then
						for _, ext in pairs(equips) do
							local st = raw_type(ext) == "table" and ext.state
							local lc = raw_type(st) == "table" and st.lasersight_context
							if raw_type(lc) == "table" then
								if raw_type(lc.laser_hit_point) == "table" then
									lc.laser_hit_point.x = nil
									lc.laser_hit_point.y = nil
									lc.laser_hit_point.z = nil
								end
								if lc.laser_sight_particle then
									if lc.is_enabled then
										safe_destroy_particle(world, lc.laser_sight_particle)
									end
									lc.laser_sight_particle = nil
								end
								lc.was_aiming = false
								lc.is_enabled = false
							end
						end
					end
					local lsights = get_slaves(em, "laser_sight")
					if lsights then
						for _, ext in pairs(lsights) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								if st.particle_effect then
									safe_destroy_particle(world, st.particle_effect)
									st.particle_effect = nil
								end
								st.was_laser_enabled = false
								if raw_type(st.laser_hit_point) == "table" then
									st.laser_hit_point.x = nil
									st.laser_hit_point.y = nil
									st.laser_hit_point.z = nil
								end
							end
						end
					end
					local custs = get_slaves(em, "customization")
					if custs then
						for _, ext in pairs(custs) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								st.current_communication_event = nil
							end
						end
					end

					-- 11) 任务目标缓存复位（Boss 血量缓存 / 防守目标倒带锁死 / 撤离警告横幅）
					local oboss = get_slaves(em, "objective_boss")
					if oboss then
						for _, ext in pairs(oboss) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								st.health_state = nil
							end
						end
					end
					local odef = get_slaves(em, "objective_defend_object")
					if odef then
						for _, ext in pairs(odef) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								st.is_finished = false
								st.previous_percent_done = nil
								st.previous_activated = nil
								st.defend_unit_spawned = false
							end
						end
					end
					local ebeac = get_slaves(em, "extract_beacon")
					if ebeac then
						for _, ext in pairs(ebeac) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" then
								st.extraction_abandoned_timer = nil
								st.too_far_away_timer = nil
							end
						end
					end

					-- 12) 全局管理器与 HUD 瞬态缓存（曳光弹 / 镜头震动 / 环境区 / 提示队列 / 复活倒计时与面板红闪）
					local efm = sg.effect_manager
					if raw_type(efm) == "table" and raw_type(efm.tracers) == "table" then
						for k, tr in pairs(efm.tracers) do
							if raw_type(tr) == "table" and tr.id then
								safe_destroy_particle(world, tr.id)
							end
							efm.tracers[k] = nil
						end
					end
					local cm = rawget(_G, "CameraManager")
					local csh = raw_type(cm) == "table" and cm.camera_shaker
					if raw_type(csh) == "table" then
						if raw_type(csh.stop_all) == "function" then pcall(csh.stop_all, csh) end
						if raw_type(csh.clear) == "function" then pcall(csh.clear, csh) end
						clear_tbl(csh.shakes)
						clear_tbl(csh.active_shakes)
					end
					local eam = sg.environment_area_manager
					if raw_type(eam) == "table" then
						if raw_type(eam.shading_environments) == "table" then
							for _, se in pairs(eam.shading_environments) do
								if raw_type(se) == "table" then
									clear_tbl(se.units)
								end
							end
						end
						eam.shading_environment_event = nil
					end
					local hm = sg.hint_manager
					if raw_type(hm) == "table" then
						hm.current_hint = nil
						clear_tbl(hm.queued_hints)
					end
					local rsm = sg.research_sample_manager
					if raw_type(rsm) == "table" then
						rsm.current_info = nil
						clear_tbl(rsm.queued_infos)
					end
					local hud_i = sg.hud
					if raw_type(hud_i) == "table" and raw_type(hud_i.hud_info) == "table" then
						for i = 1, #hud_i.hud_info do
							local hi = hud_i.hud_info[i]
							if raw_type(hi) == "table" then
								hi.downed_alert_time = nil
								hi.respawn_countdown = nil
								hi.gained_extra_life_timer = nil
								hi.remove_extra_life_timer = nil
								hi.reload_aborted_effect_timer = 0
								hi.reload_success_effect_timer = 0
								hi.was_reloading = false
								hi.is_reloading = false
								hi.KIA_sign_width = 0
								clear_tbl(hi.patrols_info)
							end
						end
					end
					if raw_type(sg.players) == "table" then
						for i = 1, #sg.players do
							local pl = sg.players[i]
							if raw_type(pl) == "table" then
								pl.revive_me_nudge_duration = nil
								pl.revive_me_nudge_cooldown = nil
							end
						end
					end
				end,

				snap_pose = function(unit, fields_or_pos, maybe_rot)
					if not (unit and Unit and Unit.alive and Unit.alive(unit)) then return end
					local fields = nil
					local pos_shadow, rot_shadow = nil, nil
					if raw_type(fields_or_pos) == "table" then
						if fields_or_pos._nt == "v3" then
							pos_shadow = fields_or_pos
							rot_shadow = maybe_rot
						else
							fields = fields_or_pos
							pos_shadow = fields.position
							rot_shadow = fields.rotation
						end
					end

					local px, py, pz = nil, nil, nil
					if raw_type(pos_shadow) == "table" and pos_shadow._nt == "v3" then
						px, py, pz = pos_shadow.x, pos_shadow.y, pos_shadow.z
					elseif fields and raw_type(fields.position_x) == "number" and raw_type(fields.position_y) == "number" and raw_type(fields.position_z) == "number" then
						px, py, pz = fields.position_x, fields.position_y, fields.position_z
					end
					local has_pos = (raw_type(px) == "number" and raw_type(py) == "number" and raw_type(pz) == "number")
					if has_pos and Vector3 then
						pcall(Unit.set_local_position, unit, 0, Vector3(px, py, pz))
					end

					local rot_angle = fields and raw_type(fields.rotation_angle) == "number" and fields.rotation_angle or nil
					local rot_q_tbl = (raw_type(rot_shadow) == "table" and rot_shadow._nt == "q") and rot_shadow or nil
					if rot_q_tbl and Quaternion and Quaternion.from_elements then
						pcall(Unit.set_local_rotation, unit, 0, Quaternion.from_elements(rot_q_tbl.x, rot_q_tbl.y, rot_q_tbl.z, rot_q_tbl.w))
					elseif rot_angle and math.normalized_angle_to_quaternion then
						local ok_q, q = pcall(math.normalized_angle_to_quaternion, rot_angle)
						if ok_q and q then
							pcall(Unit.set_local_rotation, unit, 0, q)
						end
					end

					if not (EntityAux and EntityAux.has_component and EntityAux.state) then return end
					local function set_box3(t, x, y, z)
						if raw_type(t) == "table" then t.x, t.y, t.z = x, y, z end
					end
					local function set_box4(t, qt)
						if raw_type(t) == "table" and raw_type(qt) == "table" then
							t.x, t.y, t.z, t.w = qt.x, qt.y, qt.z, qt.w
						end
					end

					if has_pos then
						if EntityAux.has_component(unit, "mover") then
							local ok_m, mst = pcall(EntityAux.state, unit, "mover")
							if ok_m and raw_type(mst) == "table" then
								set_box3(mst.last_position, px, py, pz)
								set_box3(mst.previous_position, px, py, pz)
								set_box3(mst.position, px, py, pz)
								mst.position_x, mst.position_y, mst.position_z = px, py, pz
								set_box3(mst.velocity, 0, 0, 0)
								mst.move_speed = 0
							end
						end
						if EntityAux.has_component(unit, "navmesh_mover") then
							local ok_n, nst = pcall(EntityAux.state, unit, "navmesh_mover")
							if ok_n and raw_type(nst) == "table" then
								set_box3(nst.last_position, px, py, pz)
								nst.position_x, nst.position_y, nst.position_z = px, py, pz
								-- 严禁写入临时池 Vector3.zero() 到持久表（跨帧会失效）；仅清 table 型速度
								if raw_type(nst.velocity) == "table" then
									nst.velocity.x, nst.velocity.y, nst.velocity.z = 0, 0, 0
								end
							end
						end
						if EntityAux.has_component(unit, "vehicle") then
							local ok_v, vst = pcall(EntityAux.state, unit, "vehicle")
							if ok_v and raw_type(vst) == "table" then
								set_box3(vst.previous_position, px, py, pz)
								set_box3(vst.offset_position, 0, 0, 0)
								if rot_angle then
									vst.last_rotation = rot_angle
									vst.rotation_angle = rot_angle
								end
							end
						end
						if EntityAux.has_component(unit, "drone") then
							local ok_d, dst = pcall(EntityAux.state, unit, "drone")
							if ok_d and raw_type(dst) == "table" then
								set_box3(dst.last_position, px, py, pz)
								dst.position_x, dst.position_y, dst.position_z = px, py, pz
							end
						end
						if EntityAux.has_component(unit, "spline_mover") then
							local ok_sp, spst = pcall(EntityAux.state, unit, "spline_mover")
							if ok_sp and raw_type(spst) == "table" then
								set_box3(spst.last_position, px, py, pz)
								spst.position_x, spst.position_y, spst.position_z = px, py, pz
								if rot_angle then spst.last_rotation = rot_angle end
							end
						end
						if EntityAux.has_component(unit, "throwable") then
							local ok_th, thst = pcall(EntityAux.state, unit, "throwable")
							if ok_th and raw_type(thst) == "table" then
								set_box3(thst.last_position, px, py, pz)
								set_box3(thst.position, px, py, pz)
								if rot_q_tbl then
									set_box4(thst.last_rotation, rot_q_tbl)
									set_box4(thst.rotation, rot_q_tbl)
								end
							end
						end
						if EntityAux.has_component(unit, "homing") then
							local ok_hm, hmst = pcall(EntityAux.state, unit, "homing")
							if ok_hm and raw_type(hmst) == "table" then
								set_box3(hmst.last_position, px, py, pz)
								set_box3(hmst.position, px, py, pz)
								if rot_q_tbl then
									set_box4(hmst.last_rotation, rot_q_tbl)
									set_box4(hmst.rotation, rot_q_tbl)
								end
							end
						end
						if EntityAux.has_component(unit, "track_animation") then
							local ok_ta, tast = pcall(EntityAux.state, unit, "track_animation")
							if ok_ta and raw_type(tast) == "table" then
								set_box3(tast.previous_position, px, py, pz)
							end
						end
					end

					if rot_angle or fields then
						if EntityAux.has_component(unit, "character") then
							local ok_c, cst = pcall(EntityAux.state, unit, "character")
							if ok_c and raw_type(cst) == "table" then
								if rot_angle then
									cst.last_rotation = rot_angle
									cst.rotation_angle = rot_angle
								end
								if fields and raw_type(fields.downed_aim) == "number" then
									cst.last_downed_aim = fields.downed_aim / 4
								end
								cst.old_move_speed = 0
							end
						end
						if EntityAux.has_component(unit, "enemy") then
							local ok_e, est = pcall(EntityAux.state, unit, "enemy")
							if ok_e and raw_type(est) == "table" then
								if rot_angle then
									est.last_rotation = rot_angle
									est.rotation_angle = rot_angle
								end
								if fields and raw_type(fields.turret_rotation) == "number" then
									est.last_turret_rotation = fields.turret_rotation
									est.turret_rotation = fields.turret_rotation
								end
							end
						end
						local rot_comps = { "turret", "launcher_turret", "stationary_weapon" }
						for ri = 1, #rot_comps do
							local rcn = rot_comps[ri]
							if EntityAux.has_component(unit, rcn) then
								local ok_r, rst = pcall(EntityAux.state, unit, rcn)
								if ok_r and raw_type(rst) == "table" then
									local ra = rot_angle or (fields and raw_type(fields.rotation) == "number" and fields.rotation) or nil
									if ra then rst.last_rotation = ra end
								end
							end
						end
					end
				end,

				finish = function(sg, target_ms)
					if not sg then return end
					local em = sg.entity_manager
					local world = sg.world_proxy and sg.world_proxy.get_world and sg.world_proxy:get_world()
					local vs_objs = R.vsession and R.vsession.objects
					local go_id_fn = EntityAux and EntityAux.go_id

					-- 1) 对齐跨帧比较基线，防 Seek 首帧误触发连射/开火/发火箭/过热/任务蜂鸣
					local tnames = { "turret", "launcher_turret" }
					for ti = 1, #tnames do
						local tsl = get_slaves(em, tnames[ti])
						if tsl then
							for _, ext in pairs(tsl) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" and st.rounds_remaining ~= nil then
									st.last_rounds_remaining = st.rounds_remaining
								end
							end
						end
					end
					local beams = get_slaves(em, "beamweapon")
					if beams then
						for _, ext in pairs(beams) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and raw_type(st.heat) == "number" then
								st.last_heat = st.heat
								st.was_overheated = (st.heat >= 1)
							end
						end
					end
					local arcs = get_slaves(em, "arcweapon")
					if arcs then
						for _, ext in pairs(arcs) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.heat ~= nil then
								st.old_heat = st.heat
							end
						end
					end
					local heals = get_slaves(em, "healbeam")
					if heals then
						for _, ext in pairs(heals) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.num_mags ~= nil then
								st.previous_num_mags = st.num_mags
							end
						end
					end
					local exos = get_slaves(em, "exosuit_inventory")
					if exos then
						for _, ext in pairs(exos) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.num_grenades ~= nil then
								st.old_num_grenades = st.num_grenades
							end
						end
					end
					local oints = get_slaves(em, "objective_interact_object")
					if oints then
						for _, ext in pairs(oints) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.current_stage_index ~= nil then
								st.old_stage_index = st.current_stage_index
							end
						end
					end
					local cloaks = get_slaves(em, "cloaking")
					if cloaks then
						for _, ext in pairs(cloaks) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and st.cloaked ~= nil then
								st.opacity = st.cloaked and 0 or 1
							end
						end
					end

					-- 2) 已入座角色直接一步归位到座舱（避免 prepare 解绑后重播从车外飞入驾驶舱的上车插值动画）
					local sc_cls = rawget(_G, "SeatComponent")
					local chars = get_slaves(em, "character")
					if chars and world and World and World.link_unit and raw_type(sc_cls) == "table" and raw_type(sc_cls.get_seat_settings) == "function" then
						for u, ext in pairs(chars) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and not st.is_seated and st.current_seat_unit
								and u and Unit and Unit.alive and Unit.alive(u) and Unit.alive(st.current_seat_unit) then
								local ok_ss, seat_info = pcall(sc_cls.get_seat_settings, st.current_seat_unit, st.current_seat_index or 1)
								if ok_ss and raw_type(seat_info) == "table" and seat_info.attach_node and Unit.has_node and Unit.has_node(st.current_seat_unit, seat_info.attach_node) then
									local ok_n, attach_n = pcall(Unit.node, st.current_seat_unit, seat_info.attach_node)
									if ok_n and attach_n then
										pcall(World.link_unit, world, u, 0, st.current_seat_unit, attach_n)
										st.seat_info = seat_info
										st.is_seated = true
										st.enter_vehicle_interpolation = nil
										st.exit_vehicle_interpolation = nil
										if st.use_flashlight then
											safe_flow(u, "flashlight_off")
										end
									end
								end
							end
						end
					end

					-- 3) 按角色目标态同步 perk_lasersight / 武器内置激光上下文的 wielder_is_dead / wielder_is_seated，
					--    彻底杜绝 perk_settings.lua:84,92 在目标为死亡/坐车时把 nil 传给 World.destroy_particles 崩溃
					local function sync_laser_ctx_wielder(ctx, w_unit)
						if raw_type(ctx) ~= "table" then return end
						local is_dead, is_seated = false, false
						if w_unit and Unit and Unit.alive and Unit.alive(w_unit) and EntityAux and EntityAux.has_component and EntityAux.state then
							if EntityAux.has_component(w_unit, "health") then
								local ok_h, hst = pcall(EntityAux.state, w_unit, "health")
								if ok_h and raw_type(hst) == "table" then is_dead = (hst.is_dead == true) end
							end
							if EntityAux.has_component(w_unit, "character") then
								local ok_c, cst = pcall(EntityAux.state, w_unit, "character")
								if ok_c and raw_type(cst) == "table" then is_seated = (cst.is_seated == true or cst.current_seat_unit ~= nil) end
							end
						end
						ctx.wielder_is_dead = is_dead
						ctx.wielder_is_seated = is_seated
						ctx.was_aiming = false
						ctx.is_enabled = false
					end
					local invs = get_slaves(em, "inventory")
					if invs then
						for u, ext in pairs(invs) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and raw_type(st.perk_context) == "table" then
								sync_laser_ctx_wielder(st.perk_context, u)
							end
						end
					end
					local equips = get_slaves(em, "equipment")
					if equips then
						for _, ext in pairs(equips) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and raw_type(st.lasersight_context) == "table" then
								sync_laser_ctx_wielder(st.lasersight_context, st.wielder)
							end
						end
					end

					-- 4) 空袭 / 凝固汽油 / 扫射 / 布雷按创建时间快进进度，防止 Seek 落在 15 秒存活窗口内重放整轮轰炸
					if raw_type(target_ms) == "number" and raw_type(vs_objs) == "table" and raw_type(go_id_fn) == "function" then
						local function obj_meta_for(u)
							local ok_g, gid = pcall(go_id_fn, u)
							return (ok_g and gid) and vs_objs[gid] or nil
						end
						local air_names = { "airstrike", "napalmstrike" }
						for ai_i = 1, #air_names do
							local asl = get_slaves(em, air_names[ai_i])
							if asl then
								for u, ext in pairs(asl) do
									local st = raw_type(ext) == "table" and ext.state
									local meta = obj_meta_for(u)
									if raw_type(st) == "table" and meta and raw_type(meta.create_ms) == "number" then
										local elapsed = mmax(0, (target_ms - meta.create_ms) / 1000)
										local ainfo = raw_type(st.airstrike_info) == "table" and st.airstrike_info or st
										local t_fly = raw_type(ainfo.time_until_flyby) == "number" and ainfo.time_until_flyby or 0
										local t_bomb = raw_type(ainfo.time_until_bombs) == "number" and ainfo.time_until_bombs or 0
										local n_bombs = raw_type(ainfo.num_bombs) == "number" and ainfo.num_bombs or 99
										st.time_active = elapsed
										if meta.from_kf or elapsed > t_fly then
											st.has_activated_flyby = true
										end
										if meta.from_kf or elapsed > t_bomb then
											st.has_activated_bombs = true
											st.current_bomb_number = n_bombs + 1
										end
									end
								end
							end
						end
						local strafes = get_slaves(em, "strafingrun")
						if strafes then
							for u, ext in pairs(strafes) do
								local st = raw_type(ext) == "table" and ext.state
								local meta = obj_meta_for(u)
								if raw_type(st) == "table" and meta and raw_type(meta.create_ms) == "number" then
									local elapsed = mmax(0, (target_ms - meta.create_ms) / 1000)
									local dur = raw_type(st.strafingrun_info) == "table" and raw_type(st.strafingrun_info.duration) == "number" and st.strafingrun_info.duration or 2.0
									st.time_active = elapsed
									if meta.from_kf or elapsed > 0.2 then
										st.has_activated_flyby = true
									end
									if meta.from_kf or elapsed >= dur then
										st.fire_complete = true
										safe_flow(u, "fire_end")
									end
								end
							end
						end
						local mdrops = get_slaves(em, "minedrop")
						if mdrops then
							for u, ext in pairs(mdrops) do
								local st = raw_type(ext) == "table" and ext.state
								local meta = obj_meta_for(u)
								if raw_type(st) == "table" and meta and raw_type(meta.create_ms) == "number" then
									local elapsed = mmax(0, (target_ms - meta.create_ms) / 1000)
									local minfo = raw_type(st.minedrop_info) == "table" and st.minedrop_info or nil
									local t_fly = minfo and raw_type(minfo.time_until_flyby) == "number" and minfo.time_until_flyby or 0
									local t_mine = minfo and raw_type(minfo.time_until_mines) == "number" and minfo.time_until_mines or 0
									local n_mines = minfo and raw_type(minfo.num_mines) == "number" and minfo.num_mines or 99
									st.time_active = elapsed
									if meta.from_kf or elapsed > t_fly then
										st.has_activated_flyby = true
									end
									if meta.from_kf or elapsed > t_mine then
										st.has_activated_mines = true
										st.current_mine_number = n_mines + 1
									end
								end
							end
						end

						-- 5) 手雷/火箭/地雷（explosive / mine）按目标时刻引信与碰撞态对齐，彻底杜绝 Seek 首帧幻影爆炸或延迟重炸
						local exps = get_slaves(em, "explosive")
						if exps then
							for u, ext in pairs(exps) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" then
									local einfo = raw_type(st.explosive_info) == "table" and st.explosive_info or nil
									local tue = einfo and raw_type(einfo.time_until_explosion) == "number" and einfo.time_until_explosion or nil
									local meta = obj_meta_for(u)
									if st.has_collided then
										st.has_exploded = true
										st.was_armed = (st.armed == true)
										if u and Unit and Unit.alive and Unit.alive(u) and Unit.set_unit_visibility then
											pcall(Unit.set_unit_visibility, u, false)
										end
									elseif st.armed then
										st.was_armed = true
										local el_arm = (meta and raw_type(meta.armed_ms) == "number") and mmax(0, (target_ms - meta.armed_ms) / 1000) or 0
										if tue and ((meta and meta.from_kf) or el_arm >= tue) then
											st.has_exploded = true
											st.vfx_timer = -1
											if u and Unit and Unit.alive and Unit.alive(u) and Unit.set_unit_visibility then
												pcall(Unit.set_unit_visibility, u, false)
											end
										elseif tue then
											st.has_exploded = false
											st.vfx_timer = mmax(0.05, tue - el_arm)
										else
											st.has_exploded = false
										end
									else
										st.was_armed = false
										st.has_exploded = false
										if tue then st.vfx_timer = tue end
									end
								end
							end
						end
						local mines = get_slaves(em, "mine")
						if mines then
							for u, ext in pairs(mines) do
								local st = raw_type(ext) == "table" and ext.state
								if raw_type(st) == "table" then
									local einfo = raw_type(st.explosive_info) == "table" and st.explosive_info or nil
									local tue = einfo and raw_type(einfo.time_until_explosion) == "number" and einfo.time_until_explosion or nil
									local meta = obj_meta_for(u)
									st.was_triggered = (st.triggered == true)
									if st.armed then
										st.was_armed = true
										local el_arm = (meta and raw_type(meta.armed_ms) == "number") and mmax(0, (target_ms - meta.armed_ms) / 1000) or 0
										if tue and ((meta and meta.from_kf) or el_arm >= tue) then
											st.has_exploded = true
											st.vfx_timer = -1
										elseif tue then
											st.has_exploded = false
											st.vfx_timer = mmax(0.05, tue - el_arm)
										else
											st.has_exploded = false
										end
									else
										st.was_armed = false
										st.has_exploded = false
										if tue then st.vfx_timer = tue end
									end
								end
							end
						end
					end

					-- 5b) 空投仓（hellpod）孤儿 stratagem_unit_goid 清理：
					--     Seek 落地时目标时刻所有存活对象已建完，若空投仓关联的箱子/装备此前已被拾取或销毁，
					--     entity_storage:unit(stratagem_unit_goid) 为 nil 会让原版 HellpodComponent.update_slaves:87-92 每帧 break，
					--     永远不触发 set_hellpod_spawn/close，导致空投仓卡在红色 T 形编辑器占位箭头模型。
					local hpods = get_slaves(em, "hellpod")
					local es_hp = sg.entity_storage
					local inv_goid = rawget(_G, "INVALID_GAME_OBJECT_ID")
					if hpods and es_hp and raw_type(es_hp.unit) == "function" then
						for _, ext in pairs(hpods) do
							local st = raw_type(ext) == "table" and ext.state
							if raw_type(st) == "table" and not st.is_initialized and not st.stratagem_unit
								and st.stratagem_unit_goid ~= nil and st.stratagem_unit_goid ~= inv_goid then
								local ok_u, su = pcall(es_hp.unit, es_hp, st.stratagem_unit_goid)
								if not ok_u or not su then
									st.stratagem_unit_goid = inv_goid
								end
							end
						end
					end

					-- 6) 暂停态 Seek 结束后保持音频暂停，避免微步进触发的新音效一直循环
					if R.player and R.player.paused then
						local tw = sg.world_proxy and sg.world_proxy.get_timpani_world and sg.world_proxy:get_timpani_world()
						if tw and TimpaniWorld and raw_type(TimpaniWorld.pause_all) == "function" then
							pcall(TimpaniWorld.pause_all, tw, 0)
							R.audio_paused = true
						end
					end
				end,
			}
		end

		-- 单人模式 HUD 剩余命数同步辅助函数（StateGame.update 与 Hud.update 双路径共用，避免 Hud.update 顺序/Seek 缓存漏刷）
		-- 【源码】lua__hud__hud.lua:1010-1055, 1448-1455, 2887-2982
		R.sync_solo_extra_lives = function(hud_inst, players_arg)
			if not (R.active and R.in_game) then return end
			local sg = R.state_game
			local plist = raw_type(players_arg) == "table" and players_arg or (sg and sg.players)
			if raw_type(plist) ~= "table" then return end
			local active_cnt = 0
			local solo_p, solo_slot = nil, nil
			for idx = 1, #plist do
				local p = plist[idx]
				local pgo = raw_type(p) == "table" and p.player_go
				if pgo and pgo.exists and pgo:exists() then
					active_cnt = active_cnt + 1
					solo_p = p
					solo_slot = idx
				end
			end
			local use_hud = raw_type(hud_inst) == "table" and hud_inst or (sg and raw_type(sg.hud) == "table" and sg.hud or nil)
			local hi_list = use_hud and raw_type(use_hud.hud_info) == "table" and use_hud.hud_info or nil
			local function clear_hud_extra_lives(hi)
				if raw_type(hi) ~= "table" then return end
				local gobj = hi.gui_objects
				local gui = use_hud and use_hud.hd_gui or nil
				if raw_type(gobj) == "table" and raw_type(gui) == "table" then
					if raw_type(gobj.images) == "table" and gobj.images.extra_life_icon and raw_type(gui.destroy_image) == "function" then
						pcall(gui.destroy_image, gui, gobj.images.extra_life_icon)
						gobj.images.extra_life_icon = nil
					end
					if raw_type(gobj.texts) == "table" and gobj.texts.extra_life_text and raw_type(gui.destroy_text) == "function" then
						pcall(gui.destroy_text, gui, gobj.texts.extra_life_text)
						gobj.texts.extra_life_text = nil
					end
				end
				hi.extra_lives = nil
				hi.previous_extra_lives = nil
				hi.gained_extra_life_timer = nil
				hi.remove_extra_life_timer = nil
			end
			if active_cnt ~= 1 or not solo_p then
				for idx = 1, #plist do
					local p = plist[idx]
					if raw_type(p) == "table" and p._hb_rp_lives_set then
						p.extra_lives = nil
						p._hb_rp_lives_set = nil
					end
					-- 2026-12-14 防崩：单人->多人（如多人回放开局/Seek 跳点时 P2/P3 进场）把 player.extra_lives 置 nil 后，
					-- 必须同步清空 hud_info.previous_extra_lives，否则原版 Hud:draw_extra_lives 比较
					-- previous_extra_lives < player.extra_lives 直接触发 attempt to compare number with nil 崩溃！
					local hi_c = hi_list and hi_list[idx] or nil
					if raw_type(hi_c) == "table" and (raw_type(p) ~= "table" or p.extra_lives == nil)
						and (hi_c.previous_extra_lives ~= nil or hi_c.gained_extra_life_timer ~= nil or hi_c.remove_extra_life_timer ~= nil) then
						clear_hud_extra_lives(hi_c)
					end
				end
				return
			end
			local sc = R.scanner
			local is_geno = (sg and sg.generated_level and sg.generated_level.mission_type_name == "genocide")
				or (sc and sc.is_genocide == true) or false
			local init_l = is_geno and 2 or 1
			local lives = init_l
			local sc_ready = (sc and sc.done and raw_type(sc.solo_lives_timeline) == "table") and true or false
			if sc_ready and R.player then
				lives = CoreUtil.query_solo_lives(sc.solo_lives_timeline, R.player.time_ms, init_l)
			end
			local hi = raw_type(hud_inst) == "table" and raw_type(hud_inst.hud_info) == "table" and hud_inst.hud_info[solo_slot] or nil
			local need_snap = R.solo_lives_snap_pending or solo_p.extra_lives == nil or (sc_ready and not R.solo_lives_scan_synced)
			if need_snap then
				R.solo_lives_snap_pending = false
				if sc_ready then R.solo_lives_scan_synced = true end
				if raw_type(hi) == "table" then
					-- Seek 跳点且命数变化时销毁旧缓存图元，让 draw_extra_lives 按新命数立即重绘且不播误导性的 +1/-1 飘字
					local gobj = hi.gui_objects
					local gui = raw_type(hud_inst) == "table" and hud_inst.hd_gui or nil
					if hi.extra_lives ~= lives and raw_type(gobj) == "table" and raw_type(gui) == "table" then
						if raw_type(gobj.images) == "table" and gobj.images.extra_life_icon and raw_type(gui.destroy_image) == "function" then
							pcall(gui.destroy_image, gui, gobj.images.extra_life_icon)
							gobj.images.extra_life_icon = nil
						end
						if raw_type(gobj.texts) == "table" and gobj.texts.extra_life_text and raw_type(gui.destroy_text) == "function" then
							pcall(gui.destroy_text, gui, gobj.texts.extra_life_text)
							gobj.texts.extra_life_text = nil
						end
					end
					hi.previous_extra_lives = lives
					hi.gained_extra_life_timer = nil
					hi.remove_extra_life_timer = nil
				end
			end
			solo_p.extra_lives = lives
			solo_p._hb_rp_lives_set = true
			if not R.logged_solo_lives_diag and raw_type(hi) == "table" then
				R.solo_lives_diag_frames = (R.solo_lives_diag_frames or 0) + 1
				if R.solo_lives_diag_frames >= 10 then
					R.logged_solo_lives_diag = true
					local has_icon = raw_type(hi.gui_objects) == "table" and raw_type(hi.gui_objects.images) == "table"
						and hi.gui_objects.images.extra_life_icon ~= nil
					log_msg(sformat("单人命数同步: slot=%d lives=%s init=%d geno=%s draw_lives=%s kia=%s has_ex=%s icon=%s",
						solo_slot, tostring(solo_p.extra_lives), init_l, tostring(is_geno),
						tostring(solo_p.draw_lives), tostring(hi.draw_kia_state),
						tostring(hi.has_extracted), tostring(has_icon)), "INFO")
				end
			end
		end

		-- Hud：挂载 Hud.update（支持 Tab 隐藏/显示原版 HUD 且保留 hd_gui 进度条；单人模式同步剩余命数 extra_lives）
		-- 【源码】lua__hud__hud.lua:587-593, 925-990, 1021, 1448-1455, 2887-2960
		local hud = rawget(_G, "Hud")
		if raw_type(hud) == "table" and not R.hooked.Hud then
			R.hooked.Hud = true
			local orig_hud_upd = hud.update
			if raw_type(orig_hud_upd) == "function" then
				hud.update = function(self, dt, players, a3)
					if R.active and R.in_game then
						if R.hud_hidden then
							self.hidden = true
							R.hud_was_hidden_by_us = true
						elseif R.hud_was_hidden_by_us then
							R.hud_was_hidden_by_us = false
							if raw_type(self.show) == "function" then
								pcall(self.show, self)
							else
								self.hidden = false
							end
						end
						if raw_type(R.sync_solo_extra_lives) == "function" then
							R.sync_solo_extra_lives(self, players)
						end
						-- 纵深防崩：无论任何路径导致 player.extra_lives 为 nil，确保 hud_info.previous_extra_lives 绝不残留数字，
						-- 防止原版 Hud:draw_extra_lives 报 attempt to compare number with nil
						if raw_type(self.hud_info) == "table" and raw_type(players) == "table" then
							for hi_i = 1, #self.hud_info do
								local hi = self.hud_info[hi_i]
								local pl = players[hi_i]
								if raw_type(hi) == "table" and hi.previous_extra_lives ~= nil
									and (raw_type(pl) ~= "table" or pl.extra_lives == nil) then
									hi.previous_extra_lives = nil
									hi.extra_lives = nil
									hi.gained_extra_life_timer = nil
									hi.remove_extra_life_timer = nil
								end
							end
						end
						-- 暂停时清零换弹打断红闪计时器，防止原版 Hud.draw_weapon_icon 每帧 math.random() 造成武器图标原地鬼畜抖动
						if R.player and R.player.paused and raw_type(self.hud_info) == "table" then
							for hi_i = 1, #self.hud_info do
								local hi = self.hud_info[hi_i]
								if raw_type(hi) == "table" and raw_type(hi.reload_aborted_effect_timer) == "number" and hi.reload_aborted_effect_timer > 0 then
									hi.reload_aborted_effect_timer = 0
								end
							end
						end
					end
					local saved_hud_rtdt = nil
					local wrapped_hud_rtdt = false
					if R.active and R.in_game then
						saved_hud_rtdt = _G.REAL_TIME_DT
						_G.REAL_TIME_DT = raw_type(R.sim_dt) == "number" and R.sim_dt or 0
						wrapped_hud_rtdt = true
					end
					local ok_h, r1, r2 = pcall(orig_hud_upd, self, dt, players, a3)
					if wrapped_hud_rtdt then
						_G.REAL_TIME_DT = saved_hud_rtdt
					end
					if not ok_h then
						error(r1, 0)
					end
					if R.active and R.in_game then
						local ok_b, err_b = pcall(BarUI.update_and_draw, self, "hud")
						if not ok_b then bar_diag_once("hud_err", "Hud 路径出错: " .. tostring(err_b)) end
					end
					return r1, r2
				end
			end
		end

		-- TextChat：回放中按聊天键保持历史框全亮（刷新 stopped_time = GAME_TIME，不抢焦点；关闭时原版 0.25s 淡出）
		-- 【源码】lua__widgets__text_chat.lua:251-262, 483-490
		local tc = rawget(_G, "TextChat")
		if raw_type(tc) == "table" and not R.hooked.TextChat then
			R.hooked.TextChat = true
			local orig_tc_upd = tc.update
			if raw_type(orig_tc_upd) == "function" then
				tc.update = function(self, dt, ...)
					if R.active and R.in_game then
						if R.chat_open then
							local gt = rawget(_G, "GAME_TIME")
							if raw_type(gt) == "number" then
								self.stopped_time = gt
							end
						end
						-- 暂停时仍传入真实 dt，确保鼠标滚轮在暂停期间也能翻阅聊天记录
						if R.player and R.player.paused and raw_type(R.real_dt) == "number" and R.real_dt > 0 then
							dt = R.real_dt
						end
					end
					return orig_tc_upd(self, dt, ...)
				end
			end
		end

		-- EnemyComponent.setup_slave：拖进度时补建的、目标时刻已经死了的虫子，不钻地出场
		-- 原版建从机时播 spawn_events[state.spawn_event]，默认是 "default"（虫子 = spawn_dig 钻地出来，带泥土特效），
		-- 巡逻生成用 "patrol"（= idle，直接站着）（【源码】lua__components__enemy_component.lua:524-527, 607-610；
		-- 敌人设置 spawn_events = { default = "spawn_dig", patrol = "idle" }）。
		-- 第一版（e37b700）整个跳过出场：动画停在初始状态接不上 death，虫子照样站着，用户实测没好。
		-- 现在改为：死虫的出场换成 patrol（idle，无特效），动画进入正常站立状态，之后原版 EnemyComponent.update_slaves
		-- 看到 is_dead 变真自己播 death 倒地、登记腐烂（enemy_component.lua:1102-1117）。没有 patrol 的敌人保持原样。
		local ec = rawget(_G, "EnemyComponent")
		if raw_type(ec) == "table" and not R.hooked.EnemyComponent then
			R.hooked.EnemyComponent = true
			local orig_setup = ec.setup_slave
			if raw_type(orig_setup) == "function" then
				ec.setup_slave = function(self, unit, ext, ...)
					if R.active and EntityAux and EntityAux.state and raw_type(ext) == "table" then
						local ok_h, h = pcall(EntityAux.state, unit, "health")
						local st = ext.state
						local evs = ext.settings and ext.settings.enemy_info and ext.settings.enemy_info.spawn_events
						local fake_dead = nil
						if ok_h and raw_type(h) == "table" and raw_type(h.hitpoints) == "number"
							and raw_type(h.constitution) == "number" and (h.hitpoints <= h.constitution or h.hitpoints == CFG.SEEK_ALIVE_HP_SENTINEL)
							and raw_type(st) == "table" then
							R.dead_spawn_skips = (R.dead_spawn_skips or 0) + 1
							if raw_type(evs) == "table" and evs.patrol then
								st.spawn_event = "patrol"
							elseif h.hitpoints <= h.constitution and not h.is_dead then
								-- 没有站立出场的敌人：已死的直接跳过出场（反正会被藏起来），免得冒钻地特效
								h.is_dead = true
								fake_dead = h
							end
						end
						if fake_dead then
							local ok_s, r1, r2 = pcall(orig_setup, self, unit, ext, ...)
							fake_dead.is_dead = false
							if not ok_s then error(r1, 0) end
							return r1, r2
						end
					end
					return orig_setup(self, unit, ext, ...)
				end
			end
		end

		-- TrophyManager：回放期间禁成就触发
		local tm = rawget(_G, "TrophyManager")
		if raw_type(tm) == "table" and not R.hooked.TrophyManager then
			R.hooked.TrophyManager = true
			local orig_tm_upd = tm.update
			if raw_type(orig_tm_upd) == "function" then
				tm.update = function(self, ...)
					if R.active then return end
					return orig_tm_upd(self, ...)
				end
			end
			local orig_tm_kill = tm.on_killed
			if raw_type(orig_tm_kill) == "function" then
				tm.on_killed = function(self, ...)
					if R.active then return end
					return orig_tm_kill(self, ...)
				end
			end
		end
	end

	-- 兜底：游戏退出时干净关文件
	local sd = rawget(_G, "shutdown")
	if raw_type(sd) == "function" and not R.hooked.shutdown then
		R.hooked.shutdown = true
		rawset(_G, "shutdown", function(...)
			if R.active then
				cleanup_replay_state(false)
			end
			return sd(...)
		end)
	end

	pcall(hook_foundation)
	pcall(hook_game_classes)
	do
		local bus_init = rawget(_G, "HellBoxBus")
		if raw_type(bus_init) == "table" and raw_type(bus_init.hud_add) == "function" then
			pcall(bus_init.hud_add, "netplay_replay_hud", 50, function(_st, _now)
				return CoreUtil.build_replay_hud_lines(R, R.ui and R.ui.is_chinese == true)
			end)
		end
	end

	-- WorldManager.update：延迟补挂游戏类钩子 + 飞船大厅低频轮询 netplay.txt
	local wm = rawget(_G, "WorldManager")
	if raw_type(wm) == "table" and raw_type(wm.update) == "function" and not R.hooked.wm then
		R.hooked.wm = true
		local orig_wm = wm.update
		-- 每帧一次（原版 WorldManager:update(dt) 只传 dt，定参多留两个占位）
		wm.update = function(self, dt, a1, a2)
			-- 对账：R.active 与回放基础层钩子装没装不一致（例如别处直接改了 R.active）就补装 / 补卸
			local dyn = R._dyn_hooks
			if dyn and (R.active == true) ~= (dyn.installed == true) then
				if R.active then
					pcall(R.install_replay_hooks)
				else
					pcall(R.uninstall_replay_hooks)
				end
			end
			if not R.hooked.all_done then
				pcall(hook_game_classes)
				if R.hooked.StateGame and R.hooked.StateMissionStart and R.hooked.StateTransition
					and R.hooked.NetworkRoom and R.hooked.CameraManager and R.hooked.Hud
					and R.hooked.TextChat and R.hooked.HotjoinManager and R.hooked.MissionManager then
					R.hooked.all_done = true
				end
			end
			if not R.active and not R.exiting then
				local sm = Boot and Boot.state_machine
				if sm and sm.get_current_state_name and sm:get_current_state_name() == "menu" then
					local now = os.clock()
					if now - R.last_trigger_poll >= CFG.TRIGGER_POLL_INTERVAL then
						R.last_trigger_poll = now
						local ok, err = pcall(function()
							local target_path = read_trigger_file()
							if not target_path then
								-- 用户移除了 netplay.txt，清除已消费记录以便下次放置重新触发
								R.consumed_trigger_path = nil
							elseif target_path ~= R.consumed_trigger_path then
								try_start_replay_from_menu(target_path)
							end
						end)
						if not ok then
							log_msg("探测 netplay.txt 异常: " .. tostring(err), "ERROR")
						end
					end
				end
			end
			return orig_wm(self, dt, a1, a2)
		end
	end
end
end -- if not _G._HELLBOX_NETPLAY_LOADED
