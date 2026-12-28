r"""把 mod/src 里改过的 Lua 编译后替换进脚本 bundle，生成新的 bundle 文件。

用法:
    .venv\Scripts\python mod\build.py            # 生成 mod\out\9e13b2414b41b842
    .venv\Scripts\python mod\build.py install    # 生成并覆盖游戏文件（首次自动备份原文件）
    .venv\Scripts\python mod\build.py restore    # 用备份还原游戏文件
    .venv\Scripts\python mod\build.py status     # 查看当前是 on / off
"""
import functools
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys

from bundle import LUA, compress, decompress, murmur64a, parse
import hellbox_options
import safe_write
import hellbox_hop
import gameproc
import hellbox_perf
import places
import private_overlay
try:
    from i18n import T, tr  # HellBox 里跑时有中英文切换
except ImportError:
    def tr(s):
        return s

    def T(template, *args, **kw):
        return template.format(*args, **kw)

HERE = os.path.dirname(os.path.abspath(__file__))
BUNDLE_NAME = "9e13b2414b41b842"
STEAM_APP_ID = "394510"
VANILLA_BUNDLE_SHA256 = "5ded3de9994ced0ee70597115c46c3604b754897b10de689c5b127ea8b1750a8"
BACKUP = os.path.join(HERE, "backup", BUNDLE_NAME)
OUT = os.path.join(HERE, "out", BUNDLE_NAME)
# 2026-11-20 HD1-036（用户定：和 Obsidian 能同时装）：装进游戏的不再是整份 OUT，而是 OUT 和原版比出来的补丁
#   （只含改过的脚本），放成 contents\9e13b2414b41b842.patch_N，游戏原文件保持原版。见 patch_files.py。
OUT_PATCH = OUT + ".patch"
# 2026-12-09：上次编译所用源码与配置的内容指纹（SHA256），替代 mtime 比较，
# 避免 GitHub Actions（UTC）打出的 ZIP 在东八区解压后源码 mtime 比本地旧产物早 8 小时导致跳过重编。
OUT_STAMP = OUT + ".stamp"
# 所有 HellBox（自用版、发行版、不同文件夹的测试版）共用的原版备份（2026-11-14）：
# 各自文件夹里的备份别的 HellBox 看不到，换一份 HellBox 就「无法识别」；放这里大家都找得到。只放核对过是原版的文件。
_LOCAL_LUAJIT = os.path.join(HERE, "..", "tools", "luajit-2.0", "src", "luajit.exe")
_SIBLING_LUAJIT = os.path.join(HERE, "..", "..", "Helldivers", "tools", "luajit-2.0", "src", "luajit.exe")
LUAJIT = _LOCAL_LUAJIT if os.path.exists(_LOCAL_LUAJIT) else _SIBLING_LUAJIT

# 分屏（2026-11-14）：HalfSugar 写的 CameraCTRL，作者同意收进 HellBox。
# 它的桥接和我们改的是同一个脚本文件，所以发行版编完我们的脚本后，把分屏模块叠进去，
# 一个文件里两样都有，MOD 总开关一起装 / 一起还原。它只改一个启动脚本（CAMERA_RES），我们的脚本原样保留。
# 2026-11-21 HD1-037：叠的那一步从它自带的程序（CameraCTRL-bridge.exe prepare）改成 camera_stack.py（照它源码搬的 Python），
#   发行包不再带 exe（被 3 家杀毒软件误报，N 网隔离）；分屏模块 = mod/camera/runtime.luac。和 exe 的输出逐字节一样。
import camera_stack
CAMERA_LUAC = camera_stack.CAMERA_LUAC
CAMERA_RES = 0x37048A618ABDDC81

# 游戏内资源名 -> 源文件列表（相对 mod 目录，按顺序拼接后编译）
# "vanilla:<资源名>" = 这个脚本「没有 HellBox 时」的样子：装的时候从玩家自己游戏的启动包里取出编译好的脚本，用 loadstring 原样跑
# （2026-11-19 HD1-033：发行包和公开源码都不再带反编译出来的原版脚本，见 vanilla_source）
# 2026-11-21 HD1-038（用户定：和 QoL、Dive Harder 都兼容）：取的是游戏当前启动包里的那份（原版，或 Dive Harder 改过的
#   character_state_machine），所以别的 MOD 接在同一个脚本里的代码照样跑，HellBox 的接在后面。见 base_state()。
VANILLA = "vanilla:"
PATCHES = {
    # 箱子上车 mod：原版搬箱子脚本 + 外挂的改动（2026-11-19 以前是整份改过的原版脚本 src/character_state_carry.lua）
    "lua/character_states/character_state_carry": [VANILLA + "lua/character_states/character_state_carry", "src/carry_vehicle.lua"],
    # AI 陪玩的"眼睛"：原版状态机脚本 + 末尾追加 ai_bridge
    "lua/character_states/character_state_machine": [
        VANILLA + "lua/character_states/character_state_machine",
        "src/ai_bridge.lua",
        "src/ai_mech.lua",  # HD1-012（2026-10-13）：机制表（输入、状态计时、发射器连发、出膛 / 爆炸 / 近战 / 挨打事件），录实机操作用
        "src/hb_log.lua",  # 2026-11-14：HellBox 日志本（HellBoxLog 写 hellbox/logs/game.log），要在用它的脚本前面
        "src/netrec.lua",  # 2026-11-27 HD1-042：联机数据录制器（原版回放第 1 步，自用，需 hellbox/netrec-on.txt 触发），要在 hb_log 后面
        "src/netplay.lua",  # 2026-11-27 HD1-042：原版回放端（假装房主游戏当队友，需 hellbox/netplay.txt 触发），要在 netrec 后面
        "src/hb_probe.lua",  # 2026-11-19：闪退探针（一直写 hellbox/logs/game-probe.txt 现在在干什么；没正常退出 = 可能闪退），要在 hb_log 后面
        "src/hellbox_alive.lua",  # 2026-11-25：HellBox 开没开着（心跳 hellbox-alive.txt）；关了数据 / 玩法 / 配装 / 变强按原版，要在用它的脚本前面
        "src/hellbox_follow.lua",  # 2026-12-03：联机跟随房主（房间数据 hellbox_follow），要在用到它的脚本（8p / room_gate / qol / dh / camera_link / play）前面
        "src/hellbox_8p.lua",  # 2026-11-26 HD1-039：8 人房间的规则（「多人」页开关；关着时什么都不做），要在 hb_log 后面
        "src/hellbox_room_gate.lua",  # 2026-11-23 V1.07：联机限制（当客机时只在有 MOD 的房间开几项功能），要在用它的脚本前面
        "src/recap_guard.lua",  # 2026-10-18：开机战役回顾服务器回 0 张快照时不再闪退（parent:exit 为 nil）
        "src/room_name.lua",  # 2026-10-21：自定义房间名（名字在 room_name.txt）
        "src/hellbox_room_filter.lua",  # 2026-11-21 HD1-038：找房间「筛选」里加「隐藏 HellBox 房间」（认房间名里的 [HellBox）
        "src/self_name.lua",  # 2026-11-08：自定义自己的名字（self_name.txt），要在 p2_name 前面（p2 那层包在外面）
        "src/p2_name.lua",  # 2026-10-22：自定义本地 2P 名字（名字在 p2_name.txt）
        "src/front_unlock.lua",  # 2026-10-22：没开放的战线照样能选（front_unlock.txt）+ 报复打击概率（genocide.txt）
        "src/hellbox_qol.lua",
        "src/hellbox_dh.lua",  # 2026-11-21 HD1-038：来自 Dive Harder（Oct0pu5）的四项，开关在 HellBoxOptions，要在 hellbox_qol 后面
        "src/hellbox_block.lua",  # 2026-12-03：Steam 屏蔽（拒接拉黑玩家进房 + 选房藏起被屏蔽者房间），开关在 HellBoxOptions，要在 hellbox_qol 后面
        "src/hellbox_hop.lua",  # 2026-11-20 HD1-035：半糖 HelldiversOptimization + BetterHUD（tools/make_hop.py 生成，设置 hop.txt 热生效）
        "src/hellbox_name_font.lua",  # 2026-11-26：「显示」页「名字不乱码」：字体里没有的字改用聊天字体画（字表 glyphs.py 装的时候从玩家游戏里读），要在 hellbox_hop 后面
        "src/hellbox_net_conflict.lua",  # 2026-11-29：「显示」页「网络冲突显示」：网络不稳定掉出房间时将「失去连接」显示为具体与哪位玩家断开连接（hop.txt 热生效）
        "src/hud_name_guard.lua",  # 2026-11-26：人物没了（上撤离机等）头顶名字删掉，不再按最后的位置一直印在屏幕上（原版漏洞，常开）
        "src/hellbox_results.lua",
        "src/planet_refresh.lua",  # 2026-10-22：刷新星球（窗口按钮热发请求，下次打开战役地图重新生成）
        "src/profile_tool.lua",  # 2026-11-08：HellBox「角色」「队友」页：研究点、披风、游戏内右键给好友点赞（commend_friends.txt），状态每秒写回信箱表
        # src/ai_tank_drill.lua（2026-11-01，-tank_drill N）2026-11-07 起不再打包：ai_drill.lua 认同一个老参数，两个一起装会互相抢
        "src/ai_drill.lua",  # 2026-11-07：HellBox 快速开局的出怪练习（-drill_mode only / seq，选中的怪、场上上限、节奏 1,2,…），训练关才生效
        "src/spawn_rules.lua",  # 2026-11-10 HD1-032：HellBox「出怪」页，警报/巡逻/报复关出什么怪热切换（信箱表 MAGIC_SPAWN）
        "src/enemy_params.lua",  # 2026-11-10 HD1-032：HellBox「怪物」页，按怪名改血量等设置（信箱表 MAGIC_PARAMS）
        "src/weapon_params.lua",  # 2026-11-14 V0.91：「数据修改」页武器属性块（data_live.lua 调 WeaponParamsMod.apply）
        "src/strat_params.lua",  # 2026-11-14 V0.91：「数据修改」页战备属性块（data_live.lua 调 StratParamsMod.apply）
        "src/hellbox_bus.lua",  # 2026-12-04 批次 1：公共底层总线（移速/伤害与护盾/HealthComponent单层总线/主从血量安全/样本计数/统一HUD/周期计时预警）
        "src/player_params.lua",  # 2026-11-15：「数据」页「潜兵」（血量、速度、两种无敌；data_live.lua 调 PlayerParamsMod.apply）
        "src/custom_modifiers.lua",  # 2026-12-02 V1.20.0：自定义修正参数（参数化战场机制 + ECA 触发规则引擎）
        "src/hellbox_controls.lua",  # 2026-12-04 批次 2：控件游戏侧公共工具与 K01～K03（身体/回血/护盾/受击）
        "src/hellbox_controls_action.lua",  # 2026-12-04 批次 2：控件游戏侧 K04～K05（冲刺/移动/鱼跃/跳包/操作速度）
        "src/hellbox_controls_weapon.lua",  # 2026-12-04 批次 3：控件游戏侧武器表层与 K07～K09（弹头/手感/条件增伤）
        "src/hellbox_controls_ammo.lua",  # 2026-12-04 批次 3：控件游戏侧 K10～K11（弹匣/重炮装填/打空换枪/手雷）
        "src/hellbox_controls_strat.lua",  # 2026-12-05 批次 4：控件游戏侧战备表层与 K12～K13（战备节奏/配额/搓招/信标/轰炸）
        "src/hellbox_controls_vehicle.lua",  # 2026-12-05 批次 4：控件游戏侧载具与炮台 K14～K15（载具生存火力机动/炮台无人机地雷）
        "src/hellbox_controls_enemy.lua",  # 2026-12-05 批次 5：控件游戏侧敌军公共底子与 K16（攻防/护甲/光能回盾/移速/冷却/散布狙击）
        "src/hellbox_controls_elite.lua",  # 2026-12-05 批次 5：控件游戏侧 K17～K18（阵亡成长/狂暴光环/冠军词缀/三族招牌兵种）
        "src/hellbox_controls_spawn.lua",  # 2026-12-05 批次 6：控件游戏侧出怪底子、K16 刷怪数量与 K19（同屏上限/兵种池/包夹贴脸/警报/报复关）
        "src/hellbox_controls_mission.lua",  # 2026-12-05 批次 6：控件游戏侧任务底子与 K20～K22（判负/撤离门槛/护卫/盲盒/密码/雷区/逃窜）
        "src/hellbox_controls_squad.lua",  # 2026-12-05 批次 7：控件游戏侧队友与角色 K23～K24（倒地救援/羁绊/友伤击飞/医生/击掌）
        "src/hellbox_controls_world.lua",  # 2026-12-05 批次 7：控件游戏侧世界与气候 K25～K26（天灾/重力/SUPERHOT/血月/霓虹/尸山/气候轮盘）
        "src/hellbox_controls_economy.lua",  # 2026-12-05 批次 7：控件游戏侧补给样本与增援 K27～K28（备弹/补给箱/宝箱怪/空弹纪律/样本经济/增援循环）
        "src/hellbox_controls_sense.lua",  # 2026-12-05 批次 7：控件游戏侧感官与赏金雷达 K29（醉酒镜头/爆炸巨震/眨眼黑屏/故障雷达/低血暗角/赏金标记）
        "src/data_live.lua",  # 2026-11-14 V0.91：「数据修改」页，每秒读 hellbox/data-live.txt 交给上面几个模块（要在它们后面）
        "src/ai_start_wave.lua",  # 2026-11-04：启动参数 -start_wave N 的训练关第一波就是第 N 波（冲锋虫第 5 波起才刷）
        "src/camera_link.lua",  # 2026-11-14：分屏（CameraCTRL）在游戏里自己发控制信号，不用开着 HellBox；没装分屏模块时什么都不做
        "src/hellbox_jump_fix.lua",  # 2026-11-29：跳包修复（分屏个人镜头视锥体判定 + 射线防重发 + 斜坡高度容差）
        "src/hellbox_seat_exit_fix.lua",  # 2026-11-30：下车防穿地修复（仅脚下有地面却穿地时抬回地表，悬崖外无地面仍照原版掉出）
        "src/hellbox_pod_exit_fix.lua",  # 2026-12-02：飞船出舱防卡（来自半糖 HelldiversOptimization pod_exit.lua，出舱动画卡住超时后替原版收尾）
        "src/training_loadout.lua",  # 2026-11-14：HellBox 开的训练关，出发前先弹原版选战备界面（HellBox 写 training-loadout.txt 标记）
        "src/hellbox_start.lua",  # 2026-11-16 V0.95：游戏开着、人在飞船上时 HellBox 训练直接进关（start-training.txt），要在 training_loadout 后面
        "src/hellbox_strong.lua",  # 2026-11-25 选图「变强」：一个人打报复关从第 N 波开始、复活币原地重来（hellbox_start 一个人直接进关时设）
        "src/hellbox_play.lua",
        "src/hellbox_drone_light.lua",  # 2026-11-20 HD1-035：鬼城里蜜蜂无人机带灯（借 hellbox_play 藏起来的灯，设置在 hop.txt），要在 hellbox_play 后面  # 2026-11-16 V0.95：「玩法」页（真训练场联机版 selected_trial + HellBox 版场上事件 / 换弹换枪，play.txt）
        "src/hellbox_self_bright.lua",  # 2026-11-26：「显示」页本机潜兵调亮（盔甲边缘反光 fresnel，关掉让原版重建部件；设置在 hop.txt，热生效）
        "src/hellbox_no_shake.lua",  # 2026-12-01：关闭画面震动（拦截 CameraManager / CameraShaker / FlowCallbacks 震动，同时响应 perf.txt no_shake 与旧 hop.txt no_screen_shake）
        "src/hellbox_perf.lua",  # 2026-12-01：「性能」页纯客户端画面性能优化（去雾/去焦痕/去爆炸粒子/去天气/去草丛/显卡渲染减负；perf.txt 热生效，联机可用）
        "src/host_loadout.lua",  # 2026-11-18 V0.96：房主定配装（host-loadout.txt → 房间数据 hellbox_lo → 开 HellBox 的队友锁格子）
        "src/host_loadout_menu.lua",  # 2026-11-18 V0.97：选装备界面按格子画锁 / ???（照抄原版 draw_menu，要在 host_loadout 后面）
        "src/better_loadout_menu.lua",  # 「更好的战略配备」：副武器/手雷分离、选装备界面重做、DLC 检测与成员天赋同步
        "src/better_perks.lua",  # 「更好的战略配备」：6 项天赋改动与新增（含装填大师/机动车驾驶证）
        "src/better_gear.lua",  # 「更好的战略配备」：38 项武器、背包、载具、炮台与战略配备数值及机制重做
        "src/hellbox_custom_perks.lua",  # 话题 C：自定义天赋执行引擎（28 条词条积木按人独立生效）与平台武器改造层
        "src/map_preview.lua",  # 2026-11-14：HellBox 训练模式的地图小方块图（按地图编号生成方块布局写到文件）
        "src/cursor_color.lua",  # 2026-11-03：瞄准指针 mod 的脚本部分（飘回角色的小十字换色，设置在 cursor_settings.json）
        "src/hellbox_music.lua",  # 2026-12-09：「音乐」页状态回报（独存《雨爱》与机动车车载音乐，music-state.txt）
    ],
}

# 名字长度上限（UTF-8 字节）：
# - 房间名：Steam 房间数据最多 8192 字节，热改名的信箱表也是这么大
#   （room_name_live.NAME_MAX_BYTES、src/room_name.lua / self_name.lua / p2_name.lua 的 MAX_BYTES 要一致）
# - 我的名字、2P~4P 名字：游戏的 player_go 名字字段只存 51 字节（2026-11-08 用户实测，汉字 3 字节 = 17 个字），
#   多的被游戏切掉、别人也看不到（src/self_name.lua / p2_name.lua 的 NAME_BYTES 要一致）
NAME_MAX_BYTES = 8192
PLAYER_NAME_BYTES = 51

# 自定义房间名：一行文字，空 = 用"我的名字"，那个也空 = Steam 昵称（原版）。编译时填进 src/room_name.lua 的 "@ROOM_NAME@"
ROOM_NAME_FILE = os.path.join(HERE, "room_name.txt")

# 自定义自己（主手柄）的名字：空 = Steam 昵称（原版）。编译时填进 src/self_name.lua 的 "@SELF_NAME@"
SELF_NAME_FILE = os.path.join(HERE, "self_name.txt")

# 自定义本地 2P / 3P / 4P 名字（副手柄按加入先后排）：空 = "我的名字 #手柄号"（原版是 "Steam昵称 #手柄号"）。
# 编译时填进 src/p2_name.lua 的 "@P2_NAME@" / "@P3_NAME@" / "@P4_NAME@"
P2_NAME_FILE = os.path.join(HERE, "p2_name.txt")
PN_NAME_FILES = {2: P2_NAME_FILE, 3: os.path.join(HERE, "p3_name.txt"), 4: os.path.join(HERE, "p4_name.txt")}

# 解锁其他战线（已攻破 / 新赛季还没出场的都能选）："1" = 开，空 / 没有文件 = 原版。编译时填进 src/front_unlock.lua 的 "@FRONT_UNLOCK@"
FRONT_UNLOCK_FILE = os.path.join(HERE, "front_unlock.txt")

# 报复打击概率（百分比 0~100），空 = 原版 33%。编译时填进 src/front_unlock.lua 的 "@GENOCIDE@"
# 2026-11-04 以前它跟着战线开关（开 = 100%），所以第一次读到没有这个文件时：战线开着记成 100，关着记成原版
GENOCIDE_FILE = os.path.join(HERE, "genocide.txt")

# 游戏内右键菜单给 Steam 好友点赞："1" = 开，空 / 没有文件 = 原版（好友没有点赞）。编译时填进 src/profile_tool.lua 的 "@COMMEND_FRIENDS@"
COMMEND_FRIENDS_FILE = os.path.join(HERE, "commend_friends.txt")

# 带箱子上车（2026-11-13 用户要 HellBox「MOD 开关」页能单独开关）："0" = 关（搬箱子脚本用原版），空 / 没有文件 = 开
CARRY_VEHICLE_FILE = os.path.join(HERE, "carry_vehicle.txt")

# 8 人房间（2026-11-26 HD1-039，「多人」页）："1" = 开，空 / 没有文件 = 关（原版 4 人）。
#   开着时编译填 src/hellbox_8p.lua 的 "@HELLBOX_8P@"，并把原版几个脚本里玩家数的 4 改成 8（eight_players.py）。改了要在游戏关着时重装
EIGHT_PLAYERS_FILE = os.path.join(HERE, "eight_players.txt")
# 只让 HellBox 玩家进（2026-11-29 用户定：默认合并进多人开关，开启多人拓展时自动禁止无 MOD 玩家进房）。
#   保留 get_eight_only / set_eight_only 兼容旧调用；编译时只要 eight_on() 为真，"@HELLBOX_8P_ONLY@" 恒为 "1"。
EIGHT_ONLY_FILE = os.path.join(HERE, "eight_players_only.txt")

# 瞄准指针 mod 的设置（cursor_mod.py 读写），变了要重编 src/cursor_color.lua
CURSOR_SETTINGS_FILE = os.path.join(HERE, "cursor_settings.json")


def _get_line(path):
    if not os.path.exists(path):
        return ""
    return read_text(path).lstrip("﻿").strip()


def _set_line(path, name, what, limit=NAME_MAX_BYTES):
    name = name.strip()
    if "\n" in name or "\r" in name:
        raise ValueError(T('{0}只能是一行。', what))
    if len(name.encode("utf-8")) > limit:
        raise ValueError(T('{0}太长了（最多 {1} 字节：汉字算 3，英文数字算 1）。', what, limit))
    if name != _get_line(path):
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(name + "\n")


def get_eight_players():
    return _get_line(EIGHT_PLAYERS_FILE) == "1"


def set_eight_players(on):
    _set_line(EIGHT_PLAYERS_FILE, "1" if on else "", "开关", 1)


def get_eight_only():
    return get_eight_players()


def set_eight_only(on):
    _set_line(EIGHT_ONLY_FILE, "1" if on else "", "开关", 1)


def get_carry_vehicle():
    return _get_line(CARRY_VEHICLE_FILE) != "0"


def set_carry_vehicle(on):
    _set_line(CARRY_VEHICLE_FILE, "" if on else "0", "开关", 1)



def is_public():
    return os.path.isfile(os.path.join(HERE, "public_release"))


def config_paths():
    """2026-11-30：多数用户控件改为热切换（options.txt / hop.txt / names.txt）；
    指针改色使用原版贴图补丁 + 编译进脚本的 @CURSOR_COLOR@（关闭 HellBox 后仍保留效果），保留 CURSOR_SETTINGS_FILE。"""
    names = (CURSOR_SETTINGS_FILE, __file__, hellbox_options.__file__, hellbox_hop.__file__, hellbox_perf.__file__)
    return [path for path in names if os.path.isfile(path)]


CSM_RES = "lua/character_states/character_state_machine"
# HD1-034（2026-11-19）录制接口：发行版也带 ai_bridge（眼睛）和 ai_mech（机制表），前后包一层休眠开关，
# 录制器开着（心跳文件新鲜）才采集；ai_mech 的锁血在 rec_gate_post 里关死。
REC_GATE_PRE, REC_GATE_POST = "src/rec_gate_pre.lua", "src/rec_gate_post.lua"


def _with_rec_gate(paths):
    out = []
    for path in paths:
        name = os.path.basename(path)
        if name == "ai_bridge.lua":
            out.append(REC_GATE_PRE)
        out.append(path)
        if name == "ai_mech.lua":
            out.append(REC_GATE_POST)
    return out


def patches():
    """这次要换掉的脚本。character_state_machine 里的 ai_bridge / ai_mech（录制接口）前后包一层休眠开关。
    2026-12-03 整理：自用 AI 脚本（ai_terrain / ai_menu / ai_test …）早就不在这个仓库里，「自用版不包开关」和
    「录制器单独核心」两种情况去掉了；发行版编出来的东西和以前一样（tools/core_compile_check.py 核对过）。
    2026-11-14 V0.91：带箱子上车改成热切换，搬箱子脚本一直装着（开关写在 options.txt，脚本里看 HellBoxCarryOn）。"""
    out = dict(PATCHES)
    out[CSM_RES] = _with_rec_gate(out[CSM_RES])
    return out


NAMES_LIVE = places.hb("names.txt")


def write_live_names():
    """把房间名、我的名字、2P～4P 名字写成游戏每秒热读的 names.txt（不再需要写内存或重编核心）。"""
    os.makedirs(os.path.dirname(NAMES_LIVE), exist_ok=True)
    lines = [
        "HBNAMES1",
        "room=" + get_room_name(),
        "self=" + get_self_name(),
        "p2=" + get_pn_name(2),
        "p3=" + get_pn_name(3),
        "p4=" + get_pn_name(4),
    ]
    safe_write.write_text(NAMES_LIVE, "\n".join(lines) + "\n", crlf=True)
    return NAMES_LIVE


def write_live_options():
    """把全部热切换开关写成游戏每秒读的 options.txt / hop.txt / perf.txt / names.txt。"""
    hellbox_hop.write_live(dev=not is_public())  # 2026-11-20 HD1-035：收进来的 QoL 功能（hop.txt）
    hellbox_perf.write_live()  # 「性能」页纯客户端画面减负设置（perf.txt）
    try:
        write_live_names()
    except OSError:
        pass
    g = get_genocide()
    extra = {
        "front_mode": get_front_mode(),
        "genocide": "" if g is None else str(g),
        "commend_friends": get_commend_friends(),
        "eight_players": get_eight_players(),
    }
    return hellbox_options.write_live(get_carry_vehicle(), extra=extra)


def get_room_name():
    return _get_line(ROOM_NAME_FILE)


def set_room_name(name):
    _set_line(ROOM_NAME_FILE, name, "房间名")


def get_self_name():
    return _get_line(SELF_NAME_FILE)


def _player_names(changed=None):
    """当前 我的名字 + 2P~4P 名字（changed = {几P: 新名字}，0 = 我的名字），检查有没有重名（游戏靠名字认人）。"""
    names = {0: get_self_name(), **{n: _get_line(f) for n, f in PN_NAME_FILES.items()}}
    names.update({k: v.strip() for k, v in (changed or {}).items()})
    label = lambda n: "我的名字" if n == 0 else T('{0}P 名字', n)
    seen = {}
    for n in sorted(names):
        v = names[n]
        if v and v in seen:
            raise ValueError(T('{0}和{1}一样了。游戏靠名字认人，不能重名。', label(n), label(seen[v])))
        seen.setdefault(v, n)
    return names


def set_self_name(name):
    _player_names({0: name})
    _set_line(SELF_NAME_FILE, name, "我的名字", PLAYER_NAME_BYTES)


def get_pn_name(n):
    return _get_line(PN_NAME_FILES[n])


def set_pn_name(n, name):
    _player_names({n: name})
    _set_line(PN_NAME_FILES[n], name, T('{0}P 名字', n), PLAYER_NAME_BYTES)


def pn_mail():
    """热改名发给游戏的内容："2P名字\\n3P名字\\n4P名字"（src/p2_name.lua 认这个格式）。"""
    return "\n".join(get_pn_name(n) for n in (2, 3, 4))


def get_commend_friends():
    return _get_line(COMMEND_FRIENDS_FILE) == "1"


def set_commend_friends(on):
    _set_line(COMMEND_FRIENDS_FILE, "1" if on else "", "开关", 1)


# 2026-11-23 用户定（V1.06）：解锁战线三选一。front_unlock.txt 存："" 关 / "1" 普通星区 / "home" 进攻母星 /
#   "se1"～"se3" 保卫超级地球（虫族 / 生化人 / 光能者）。后两种也带普通解锁（被攻破、没出场的战线照样能进）。
FRONT_MODES = ("", "1", "home", "se1", "se2", "se3")


def get_front_mode():
    v = _get_line(FRONT_UNLOCK_FILE)
    return v if v in FRONT_MODES else ""


def set_front_mode(mode):
    if mode not in FRONT_MODES:
        mode = ""
    if not os.path.exists(GENOCIDE_FILE):
        set_genocide(get_genocide())  # 旧设置跟战线走，只迁移一次
    # 值是 FRONT_MODES 里的一个（最长 "home" 4 个字符）；原来长度上限写的 1 是开 / 关时代留下的，选进攻母星、超级地球会报「开关太长了」
    _set_line(FRONT_UNLOCK_FILE, mode, "开关", max(len(m) for m in FRONT_MODES))


def front_event():
    """给 front_unlock.lua 的事件部分："" / "home" / "se1"～"se3"。"""
    m = get_front_mode()
    return m if m != "1" else ""


def get_front_unlock():
    return get_front_mode() != ""


def set_front_unlock(on):
    set_front_mode("1" if on else "")


def get_genocide():
    """报复打击概率百分比（int）；None = 原版。"""
    if not os.path.exists(GENOCIDE_FILE):
        return 100 if get_front_unlock() else None
    s = _get_line(GENOCIDE_FILE)
    if not s.isdigit():
        return None
    return max(0, min(100, int(s)))


def set_genocide(percent):
    """percent = 0~100，None = 原版。"""
    s = "" if percent is None else str(max(0, min(100, int(percent))))
    if not os.path.exists(GENOCIDE_FILE) or s != _get_line(GENOCIDE_FILE):
        with open(GENOCIDE_FILE, "w", encoding="utf-8", newline="\n") as f:
            f.write(s + "\n")


def front_mail():
    """热切换时写进 front_unlock 信箱的内容（格式见 src/front_unlock.lua 文件头）。"""
    g = get_genocide()
    return f"f={1 if get_front_unlock() else 0};g={'' if g is None else g};e={front_event()}"


def lua_quote(text):
    """转成 Lua 字符串字面量：可打印 ASCII 原样，其余字节写成 \\ddd。"""
    out = []
    for b in text.encode("utf-8"):
        c = chr(b)
        out.append(c if 32 <= b < 127 and c not in '"\\' else f"\\{b:03d}")
    return '"' + "".join(out) + '"'


def read_text(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def source_files(paths):
    """清单里真正在磁盘上的源文件（去掉 vanilla: 那几项），绝对路径。"""
    return [private_overlay.path("mod/" + p) for p in paths if not p.startswith(VANILLA)]


# 设成核对过的原版包（解压后）时，编译不看这台电脑游戏里装了什么（tools/core_compile_check.py 用）
BASE_RAW_OVERRIDE = None
_raw_cache = {}


def _base_raw():
    """HellBox 接在哪个包上（解压后）：游戏当前启动包现在的样子，见 base_state()。"""
    if BASE_RAW_OVERRIDE is not None:
        return BASE_RAW_OVERRIDE
    st = base_state()
    if st["problem"]:
        raise RuntimeError(st["problem"])
    if _raw_cache.get("sha") != st["sha"]:
        raw, size = decompress(st["data"])
        _raw_cache.clear()
        _raw_cache.update(sha=st["sha"], raw=raw[:size])
    return _raw_cache["raw"]


def _lua_blob(raw, res):
    """包（解压后）里 res 这个脚本的资源数据（带 8 字节资源头）；没有返回 None。"""
    want = murmur64a(res.encode())
    for t, name, variants in parse(raw):
        if t == LUA and name == want:
            _lang, off, size = variants[0]
            return raw[off:off + size]
    return None


def vanilla_bytecode(res):
    """当前启动包里 res 这个脚本编译好的 bytecode（去掉资源头 8 字节）。"""
    blob = _lua_blob(_base_raw(), res)
    if blob is None:
        raise RuntimeError(f"游戏的启动包里没有 {res}")
    assert blob[8:11] == b"\x1bLJ", res
    return blob[8:]


def vanilla_source(res):
    """一段 Lua：把原版 bytecode 写成字符串常量，用 loadstring 原样跑（参数照传）。
    放在 do ... end 里，不多占拼接后整个文件的局部变量名额。游戏是 LuaJIT 2.0.3，带 loadstring。"""
    parts = []
    for c in vanilla_bytecode(res):
        parts.append(chr(c) if 32 <= c < 127 and c not in (34, 92) else "\\%03d" % c)
    return ("-- HellBox：原版 " + res + "（从玩家自己游戏里的原版脚本包取出，原样运行）\n"
            "do\n\tlocal vanilla = assert(loadstring(\"" + "".join(parts) + "\", \"@" + res + "\"))\n"
            "\tvanilla(...)\nend\n")


def source_text(path):
    """清单里一项的 Lua 文本：vanilla: = 原版（见 vanilla_source），其余读 mod 目录下的文件（去掉 BOM）。"""
    if path.startswith(VANILLA):
        return vanilla_source(path[len(VANILLA):])
    return read_text(private_overlay.path("mod/" + path)).lstrip("﻿")


def steam_roots():
    """从注册表找 Steam 安装目录（可能有多个来源，去重保序）。"""
    import winreg
    roots = []
    for hive, key, value in ((winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam", "SteamPath"),
                             (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"),
                             (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Valve\Steam", "InstallPath")):
        try:
            with winreg.OpenKey(hive, key) as k:
                path = os.path.normpath(winreg.QueryValueEx(k, value)[0])
        except OSError:
            continue
        if os.path.isdir(path) and path.lower() not in [r.lower() for r in roots]:
            roots.append(path)
    return roots


def steam_libraries():
    libs = []
    for root in steam_roots():
        libs.append(root)
        vdf = os.path.join(root, "steamapps", "libraryfolders.vdf")
        if os.path.exists(vdf):
            for m in re.finditer(r'"path"\s+"([^"]+)"', read_text(vdf)):
                libs.append(os.path.normpath(m.group(1).replace("\\\\", "\\")))
    seen, out = set(), []
    for lib in libs:
        if lib.lower() not in seen and os.path.isdir(lib):
            seen.add(lib.lower())
            out.append(lib)
    return out


@functools.cache
def game_dir():
    """自动定位 Helldivers 安装目录：Steam 各个库里找 appmanifest_394510.acf 的 installdir。"""
    for lib in steam_libraries():
        apps = os.path.join(lib, "steamapps")
        installdir = "Helldivers"
        acf = os.path.join(apps, f"appmanifest_{STEAM_APP_ID}.acf")
        if os.path.exists(acf):
            m = re.search(r'"installdir"\s+"([^"]+)"', read_text(acf))
            if m:
                installdir = m.group(1)
        path = os.path.join(apps, "common", installdir)
        if os.path.exists(os.path.join(path, "contents", BUNDLE_NAME)):
            return path
    raise RuntimeError("没有找到 Helldivers 的安装目录（在 Steam 各个库里都没找到）。")


def backup_root():
    """原版备份放哪（2026-12-03 用户定：放游戏文件夹里，不占 C 盘）：<游戏>/hellbox_backup。
    Steam 校验完整性就算清掉它，游戏也已经是原版了，下次装核心再从游戏里备份（只收核对过是原版的）。
    找不到游戏才退回旧位置 %APPDATA%/Arrowhead/Helldivers/hellbox/backup。"""
    try:
        return os.path.join(game_dir(), "hellbox_backup")
    except RuntimeError:
        return places.hb("backup")


def shared_backup(*parts):
    """所有 HellBox 共用的原版备份里的一个文件。新位置有就用新位置；没有而旧位置（APPDATA）有，
    先用旧的（后台 migrate_backup 正在搬）；都没有返回新位置（写进新位置）。"""
    new = os.path.join(backup_root(), *parts)
    if os.path.exists(new):
        return new
    old = places.hb("backup", *parts)
    if os.path.exists(old):
        return old
    return new


def migrate_backup():
    """把旧位置（APPDATA）的原版备份搬到游戏文件夹：先复制成 .tmp、核对大小一样再换名，
    最后才删旧文件；新位置已有同样大小的就只删旧的。中途出错就停，旧文件留着。返回搬了几个。"""
    old_root = places.hb("backup")
    try:
        new_root = backup_root()
    except Exception:
        return 0
    if not os.path.isdir(old_root) or os.path.normcase(os.path.abspath(old_root)) == os.path.normcase(os.path.abspath(new_root)):
        return 0
    moved = 0
    for dirpath, _dirs, files in os.walk(old_root):
        for name in files:
            src = os.path.join(dirpath, name)
            dst = os.path.join(new_root, os.path.relpath(src, old_root))
            try:
                size = os.path.getsize(src)
                if not (os.path.exists(dst) and os.path.getsize(dst) == size):
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    tmp = dst + ".tmp"
                    shutil.copyfile(src, tmp)
                    if os.path.getsize(tmp) != size:
                        os.remove(tmp)
                        return moved
                    os.replace(tmp, dst)
                os.remove(src)
                moved += 1
            except OSError:
                return moved
    for dirpath, _dirs, _files in sorted(os.walk(old_root), key=lambda t: len(t[0]), reverse=True):
        try:
            os.rmdir(dirpath)  # 只删空文件夹
        except OSError:
            pass
    return moved


def game_bundle():
    return os.path.join(game_dir(), "contents", BUNDLE_NAME)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def write(path, data):
    """先写临时文件再换上（写到一半被关 / 断电原文件还完整）；换不了才直接写，见 safe_write.py。"""
    safe_write.write_bytes(path, data)


def safe_copy(src, dst, to_game=False):
    """复制文件，同样先写临时文件再换上。to_game = 往游戏目录里放：换之前再查一次游戏开没开
    （装 MOD 要十几秒，中途有人开了游戏就停下，游戏文件保持原样）。"""
    with open(src, "rb") as f:
        data = f.read()
    if to_game and game_running():
        raise RuntimeError("装的过程中游戏被打开了，已停下，游戏文件没动。请关掉游戏再试。")
    try:
        write(dst, data)
    except PermissionError as e:
        raise RuntimeError("游戏文件被占用（游戏可能正在启动），已停下。请关掉游戏再试。") from e


def compile_lua(res, sources, eight_capable=False):
    """把 sources 拼接成一个文件（去掉各自的 BOM）后编译成 bytecode。
    2026-11-30：所有用户设置改为游戏运行时热读取（options.txt / hop.txt / names.txt），
    这里编译进静态安全默认值，使核心补丁与用户开关解耦。"""
    base = os.path.join(HERE, "out", res.rsplit("/", 1)[-1])
    text = "\n".join(source_text(s) for s in sources)
    text = text.replace('"@ROOM_NAME@"', lua_quote(""))
    text = text.replace('"@SELF_NAME@"', lua_quote(""))
    for n in (2, 3, 4):
        text = text.replace(f'"@P{n}_NAME@"', lua_quote(""))
    text = text.replace('"@HELLBOX_8P@"', lua_quote("1" if eight_capable else ""))
    text = text.replace('"@HELLBOX_8P_ONLY@"', lua_quote("1" if eight_capable else ""))
    text = text.replace('"@HELLBOX_DEV_BUILD@"', lua_quote("1" if private_overlay.dev_build() else ""))
    text = text.replace('"@COMMEND_FRIENDS@"', lua_quote(""))
    text = text.replace('"@FRONT_UNLOCK@"', lua_quote(""))
    text = text.replace('"@FRONT_EVENT@"', lua_quote(""))
    text = text.replace('"@GENOCIDE@"', lua_quote(""))
    if '"@HELLBOX_OPTIONS@"' in text:
        text = text.replace('"@HELLBOX_OPTIONS@"', hellbox_options.lua_options(lua_quote))
    if '"@HELLBOX_HOP@"' in text:
        text = text.replace('"@HELLBOX_HOP@"', hellbox_hop.lua_defaults(lua_quote, dev=not is_public()))
    if '"@HELLBOX_PERF@"' in text:
        text = text.replace('"@HELLBOX_PERF@"', hellbox_perf.lua_defaults(lua_quote))
    if '"@HELLBOX_GLYPHS@"' in text:
        import glyphs  # 2026-11-26 名字不乱码：游戏字体里有哪些字（读不到就是 nil，游戏里只做长名字截断）
        try:
            table = glyphs.lua_table(game_dir(), lua_quote)
        except Exception:
            table = "nil"
        text = text.replace('"@HELLBOX_GLYPHS@"', table)
    if '"@CURSOR_COLOR@"' in text:
        import cursor_mod  # 放这里避免互相 import
        text = text.replace('"@CURSOR_COLOR@"', lua_quote(cursor_mod.lua_setting()))
    with open(base + ".lua", "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    # luajit -b 需要在它自己的 src 目录下运行才能找到 jit/bcsave.lua
    subprocess.run([LUAJIT, "-b", "-s", base + ".lua", base + ".ljbc"], check=True, cwd=os.path.dirname(LUAJIT),
                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))  # HellBox.exe 里不闪黑窗口
    return read(base + ".ljbc")


def rebuild(raw, replace, raw_replace=None):
    """replace: {lua 资源名哈希: 新 bytecode}；raw_replace: {(type, name): 新原始字节}。其余字节保持原样。"""
    raw_replace = raw_replace or {}
    n = struct.unpack_from("<I", raw, 0)[0]
    head = 4 + 256 + 16 * n
    out = [raw[:head]]
    off = head
    done = set()
    done_raw = set()
    for _ in range(n):
        t, name, nv, so = struct.unpack_from("<QQII", raw, off)
        vs = [struct.unpack_from("<III", raw, off + 24 + 12 * i) for i in range(nv)]
        off += 24 + 12 * nv
        datas = []
        for lang, size, ss in vs:
            datas.append(raw[off:off + size])
            off += size
        if t == LUA and name in replace:
            assert nv == 1, "lua 资源只应有一个变体"
            old = datas[0]
            assert old[8:11] == b"\x1bLJ" and struct.unpack_from("<I", old, 0)[0] == len(old) - 8
            bc = replace[name]
            datas = [struct.pack("<I", len(bc)) + old[4:8] + bc]
            vs = [(vs[0][0], len(datas[0]), vs[0][2])]
            done.add(name)
        elif (t, name) in raw_replace:
            assert nv == 1, "raw_replace 资源只应有一个变体"
            datas = [raw_replace[(t, name)]]
            vs = [(vs[0][0], len(datas[0]), vs[0][2])]
            done_raw.add((t, name))
        out.append(struct.pack("<QQII", t, name, nv, so))
        out += [struct.pack("<III", *v) for v in vs]
        out += datas
    assert done == set(replace) and done_raw == set(raw_replace), "有资源没找到"
    assert raw[off:].strip(b"\0") == b"", "资源之后的填充不是全 0"
    return b"".join(out)


EIGHT_CAPABLE_FILE = os.path.join(HERE, "out", "eight_capable.txt")


def eight_on():
    """多人拓展用户开关当前是否打开。"""
    return get_eight_players()


def eight_capable_now():
    """当前装好的核心是否包含 13 人字节码（若与 QoL / Dive Harder 冲突则自动降级跳过）。"""
    try:
        return read_text(EIGHT_CAPABLE_FILE).strip() == "1"
    except OSError:
        return True


EIGHT_FILES = [os.path.join(HERE, "eight_players.py"), os.path.join(HERE, "ljbc.py")]


def eight_replacements(raw):
    """2026-11-30：多人拓展改为热切换 —— 安装核心时默认尝试打入 13 人字节码（关闭开关时 hellbox_8p.lua 按原版 4 人运行）。
    如果这几个原版脚本被别的 MOD（QoL / Dive Harder）改过，优雅降级跳过，不阻断核心安装。返回 (replace_dict, capable_bool)。"""
    import eight_players
    try:
        return eight_players.replacements(raw), True
    except eight_players.NotVanilla as e:
        print(T("提示：13 人房间所需脚本 {0} 被其他 MOD 改过，已跳过多人拓展字节码（不影响核心其余功能）。", e.args[0]))
        return {}, False


def camera_enabled():
    """发行版、带了分屏模块时才叠分屏模块（自用版带本地 2P 的 AI，分屏只认一个本地玩家，不装）。"""
    return is_public() and os.path.isfile(CAMERA_LUAC)


VANILLA_BOOT = "resource_packages/boot"
DIVE_HARDER_BOOT = "resource_packages/boot_dh"
# 2026-11-21 HD1-038：装了 Dive Harder 不再停下，HellBox 跟着它的启动包装（见 core_bundle）；只剩启动包文件不在这一种拦
BOOT_MISSING_MSG = ("游戏的启动配置（contents\\settings.ini）指向的启动包不在游戏目录里（可能是别的 MOD 没装完或卸了一半），"
                    "游戏自己也开不了。请重装 / 卸载那个 MOD，或在 Steam 里验证游戏文件完整性，再打开「核心」。游戏文件没动。")
BASE_HAS_HELLBOX_MSG = ("游戏的启动包里已经有 HellBox 的脚本（以前整份替换装的旧版，又找不到原版备份），没法再往上装。"
                        "请在 Steam 里验证游戏文件完整性，再打开「核心」。")
BASE_BAD_MSG = "HellBox 认不出现在游戏的启动包（里面找不到要改的脚本）。请在 Steam 里验证游戏文件完整性，再打开「核心」。"


def boot_package():
    """游戏 contents/settings.ini 里顶层的 boot_package（去掉注释）；读不到返回 None。
    2026-11-19 发行抢先版：有玩家装了 Dive Harder（改成 boot_dh），分屏程序按它去找 Dive Harder 的启动包、报找不到文件；
    而且游戏开机走的不是原版启动包，HellBox 整个不生效。"""
    import re
    try:
        text = read_text(os.path.join(game_dir(), "contents", "settings.ini"))
    except (OSError, RuntimeError, UnicodeDecodeError):
        return None
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    m = re.search(r'^﻿?boot_package\s*=\s*"([^"]*)"', text, flags=re.M)
    return m.group(1) if m else None


def core_bundle():
    """游戏开机读的启动包（contents 里的文件名）。settings.ini 的 boot_package 是包名，文件名 = 包名的 murmur64a：
    原版 resource_packages/boot = 9e13b2414b41b842，Dive Harder 的 resource_packages/boot_dh = 05cd02202827e9a0。
    2026-11-21 HD1-038：HellBox 的核心补丁盖在它上面（以前只认原版那个，装了 Dive Harder 就停下）。读不到 = 原版。"""
    pkg = boot_package()
    if not pkg or pkg == VANILLA_BOOT:
        return BUNDLE_NAME
    return "%016x" % murmur64a(pkg.encode())


def core_path():
    return os.path.join(contents_dir(), core_bundle())


def check_boot():
    """启动配置指向的启动包不在游戏目录里：停下说清楚，什么都不动。"""
    if not os.path.isfile(core_path()):
        raise RuntimeError(BOOT_MISSING_MSG)


def _stamp(path):
    try:
        st = os.stat(path)
        return (path, st.st_size, st.st_mtime_ns)
    except OSError:
        return (path, None, None)


_base_cache = {}


def base_state():
    """HellBox 接在什么上面（2026-11-21 HD1-038）：游戏当前启动包现在的样子。
      - 原版：9e13 原文件；装了 QoL：QoL 换掉的 9e13（它改的 62 个脚本里没有我们改的那几个，补丁只顶替我们那几个）；
      - 装了 Dive Harder：它的 05cd…（9e13 的复制，character_state_machine 里接了它的代码，我们再接在后面）。
      - 以前「整份替换」装的老 HellBox（9e13 里只有我们的脚本和原版不同）：底子用原版备份（install 会先把原文件换回原版）。
    返回 {"bundle", "data"（压缩的整包）, "sha", "old_whole", "problem"（装不了的原因，没有 = None）}。
    按启动包和 9e13 的大小 / 修改时间缓存（状态检查每秒都调）。"""
    contents = contents_dir()
    name = core_bundle()
    path = os.path.join(contents, name)
    key = (_stamp(path), _stamp(game_bundle()), _stamp(BACKUP))
    if _base_cache.get("key") == key:
        return _base_cache["value"]
    st = {"bundle": name, "data": None, "sha": None, "old_whole": False, "problem": None}
    if not os.path.isfile(path):
        st["problem"] = tr(BOOT_MISSING_MSG)
    else:
        data = read(path)
        sha = hashlib.sha256(data).hexdigest()
        if name == BUNDLE_NAME and sha != VANILLA_BUNDLE_SHA256 and old_whole_file(data):
            st["old_whole"] = True
            if os.path.exists(BACKUP) and is_vanilla(BACKUP):
                data, sha = read(BACKUP), VANILLA_BUNDLE_SHA256
        st["data"], st["sha"] = data, sha
        try:
            raw, size = decompress(data)
            raw = raw[:size]
            for res in PATCHES:
                blob = _lua_blob(raw, res)
                if blob is None or blob[8:11] != b"\x1bLJ":
                    st["problem"] = tr(BASE_BAD_MSG)
                    break
                if b"HellBox" in blob:  # 我们每个版本的脚本里都有这个字样，原版 / QoL / Dive Harder 里没有
                    st["problem"] = tr(BASE_HAS_HELLBOX_MSG)
                    break
        except Exception:
            st["problem"] = tr(BASE_BAD_MSG)
    _base_cache["key"], _base_cache["value"] = key, st
    return st


OUT_BASE = OUT + ".base"  # 上次编译接在哪个包上：「包名 sha256」一行。底子变了（装 / 卸 QoL、Dive Harder）要重编


def base_matches():
    """上次编好的东西接的底子就是游戏现在的启动包。"""
    try:
        with open(OUT_BASE, encoding="utf-8") as f:
            text = f.read().split()
    except OSError:
        return False
    st = base_state()
    return text == [st["bundle"], st["sha"] or ""]


def dive_harder_on():
    """游戏现在是不是从 Dive Harder 的启动包启动（2026-11-21 HD1-038：它在的话 HellBox 里来自它的几项让给它）。认不出就当没有。"""
    try:
        return core_bundle() == "%016x" % murmur64a(DIVE_HARDER_BOOT.encode())
    except Exception:
        return False


def stack_camera(raw, extra_modules=None, include_camera=None):
    """把分屏模块（及外部 BridgeCore 模块）叠进编好的脚本数据（解压后的整包，压缩之前）。
    2026-11-21 起用 camera_stack.py，不再调分屏 exe；2026-11-30 起兼容 BridgeCore 叠加的模块。"""
    if include_camera is None:
        include_camera = camera_enabled()
    try:
        return camera_stack.stack(raw, extra_modules=extra_modules, include_camera=include_camera)
    except camera_stack.CameraError as e:
        raise RuntimeError("分屏模块叠不进去：" + str(e))


_CSM_KEY = (LUA, murmur64a(CSM_RES.encode()))
_BOOT_KEY = (LUA, CAMERA_RES)
_patch_inspect_cache = {}


def _inspect_patch_file(path):
    """检查单个 .patch_N 文件是不是 HellBox 核心补丁、以及它的 BOOT_ID 里叠了哪些 BridgeCore 模块。
    按 (path, size, mtime_ns) 缓存，状态轮询零重复解压。"""
    key = _stamp(path)
    if key[1] is None:
        return None
    cached = _patch_inspect_cache.get(path)
    if cached and cached[0] == key:
        return cached[1]
    import patch_files
    info = {"has_hellbox": False, "has_boot": False, "boot_base": None, "boot_modules": None, "boot_meta": None}
    try:
        props, ents = patch_files.read_entries(path, want={_CSM_KEY, _BOOT_KEY})
        info["props"] = props
        csm = ents.get(_CSM_KEY)
        if csm and csm[1] and b"HellBox" in csm[1][0][1]:
            info["has_hellbox"] = True
        boot_ent = ents.get(_BOOT_KEY)
        if boot_ent and boot_ent[1]:
            flags, variants = boot_ent
            lang, blob, ss = variants[0]
            if len(blob) > 8 and blob[8:11] == b"\x1bLJ":
                info["has_boot"] = True
                info["boot_meta"] = (flags, lang, blob[4:8], ss)
                try:
                    base_chunk, mods = camera_stack.split_embedded(blob[8:])
                    info["boot_base"] = base_chunk
                    info["boot_modules"] = mods
                except camera_stack.CameraError:
                    pass
    except Exception:
        pass
    _patch_inspect_cache[path] = (key, info)
    return info


def _hellbox_core_slots(contents, bundle):
    """返回游戏里属于 HellBox 核心补丁的所有槽位编号（升序）。
    即使外部工具（如 BridgeCore / HD1桥接工坊）原地往 HellBox 的 patch_N 叠了启动模块、导致 sha256 变化，
    也能凭补丁内的 HellBox 核心脚本精准识别，不再误判成别人补丁而一直新建 patch_N。"""
    import patch_files
    out = []
    rec = patch_files.load_record()
    r = rec.get(bundle)
    if r and not r.get("empty") and r.get("what") == "core":
        p = patch_files.path_of(contents, bundle, r["slot"])
        try:
            if os.path.getsize(p) == r["size"]:
                out.append(r["slot"])
        except OSError:
            pass
    for slot in patch_files.slots(contents, bundle):
        if slot in out:
            continue
        info = _inspect_patch_file(patch_files.path_of(contents, bundle, slot))
        if info and info["has_hellbox"]:
            out.append(slot)
    return sorted(out)


def scan_external_bridge_modules(contents, bundle):
    """按 BridgeCore layers.rs 规则扫描 bundle 本体及各 .patch_N，取出当前生效层上的外部 BridgeCore 模块
    （例如 captain / recorder / enemy / optimization；若 HellBox 开着分屏则排除 camera，否则连外部 camera 也保留）。"""
    import patch_files
    exclude = {"camera"} if camera_enabled() else set()
    # 先确定可达层，再从高到低找 BOOT_ID。不能先按“能否解析”过滤层，
    # 否则会把已被未知启动脚本覆盖的旧模块误当成当前模块。
    layers = [os.path.join(contents, bundle)]
    for expected, slot in enumerate(patch_files.slots(contents, bundle)):
        if slot != expected:
            break
        layers.append(patch_files.path_of(contents, bundle, slot))
    for path in reversed(layers):
        try:
            _props, entries = patch_files.read_entries(path, want={_BOOT_KEY})
        except Exception as exc:
            # 读取失败时无法确认该层是否覆盖了 BOOT_ID，不能退回低层。
            raise RuntimeError(f"无法读取启动资源层 {path}；已停止桥接合并：{exc}") from exc
        if _BOOT_KEY not in entries:
            continue
        try:
            _flags, variants = entries[_BOOT_KEY]
            if len(variants) != 1:
                raise camera_stack.CameraError("启动资源必须有且仅有一个版本")
            _lang, blob, stream_size = variants[0]
            if stream_size or len(blob) <= 8 or struct.unpack_from("<I", blob)[0] != len(blob) - 8:
                raise camera_stack.CameraError("启动资源长度或 stream 信息不受支持")
            camera_stack.validate_bytecode(blob[8:])
            base_chunk, mods = camera_stack.split_embedded(blob[8:])
            if hashlib.sha256(base_chunk).hexdigest() != camera_stack.VANILLA_SCRIPT_SHA:
                raise camera_stack.CameraError("启动脚本版本未验证")
        except (camera_stack.CameraError, ValueError, IndexError, struct.error) as exc:
            raise RuntimeError(
                f"最高生效启动脚本不受支持：{path}；已停止桥接合并，不使用低层旧模块：{exc}"
            ) from exc
        return {k: v for k, v in mods.items() if k not in exclude}
    return {}


def _apply_external_bridge_to_patch(patch_bytes, ext_mods):
    """把外部 BridgeCore 模块（ext_mods）无损合并进 HellBox 的核心补丁 bytes（不改 OUT_PATCH 原件）。"""
    if not ext_mods:
        return patch_bytes
    import patch_files
    props, ents = patch_files.entries_of(patch_bytes)
    boot_ent = ents.get(_BOOT_KEY)
    if boot_ent and boot_ent[1]:
        flags, variants = boot_ent
        lang, blob, ss = variants[0]
        base_chunk, own_mods = camera_stack.split_embedded(blob[8:])
        header4 = blob[4:8]
    else:
        # HellBox 未启用分屏，OUT_PATCH 不含 BOOT_ID：从底包取出原版 BOOT_ID 作为载体
        base_raw = _base_raw()
        boot_blob = None
        for t, name, variants in parse(base_raw):
            if t == LUA and name == CAMERA_RES:
                lang, off, sz = variants[0]
                boot_blob = base_raw[off:off + sz]
                flags, ss = 0, 0
                break
        if boot_blob is None:
            return patch_bytes
        base_chunk, own_mods = camera_stack.split_embedded(boot_blob[8:])
        header4 = boot_blob[4:8]
    merged = dict(ext_mods)
    if camera_enabled():
        merged["camera"] = camera_stack.load_module()
    else:
        for k, v in own_mods.items():
            merged.setdefault(k, v)
    new_chunk = camera_stack.compose_boot(base_chunk, merged)
    new_blob = struct.pack("<I", len(new_chunk)) + header4 + new_chunk
    ents[_BOOT_KEY] = (flags, [(lang, new_blob, ss)])
    return patch_files.make_patch(props, ents)


def _core_patch_matches(contents, bundle, slot):
    """检查磁盘上 bundle.patch_{slot} 是否与当前 OUT_PATCH 等价：
    完全一致返回 True；若仅 BOOT_ID 被 BridgeCore 叠加了外部模块（除 BOOT_ID 外资源全等且 camera 模块一致）也返回 True。"""
    import patch_files
    if not os.path.exists(OUT_PATCH):
        return False
    p = patch_files.path_of(contents, bundle, slot)
    if not os.path.isfile(p):
        return False
    out_bytes = read(OUT_PATCH)
    disk_bytes = read(p)
    if disk_bytes == out_bytes:
        return True
    try:
        _dp, disk_ents = patch_files.entries_of(disk_bytes)
        _op, out_ents = patch_files.entries_of(out_bytes)
    except Exception:
        return False
    disk_other = {k: v for k, v in disk_ents.items() if k != _BOOT_KEY}
    out_other = {k: v for k, v in out_ents.items() if k != _BOOT_KEY}
    if disk_other != out_other:
        return False
    # 核对 BOOT_ID：必须能用 BridgeCore 协议无损拆解，底层是原版，且包含 HellBox 要求的 camera 模块
    disk_boot = disk_ents.get(_BOOT_KEY)
    if not disk_boot or not disk_boot[1]:
        return not camera_enabled()
    blob = disk_boot[1][0][1]
    if len(blob) <= 8 or blob[8:11] != b"\x1bLJ":
        return False
    try:
        base_chunk, mods = camera_stack.split_embedded(blob[8:])
    except camera_stack.CameraError:
        return False
    if hashlib.sha256(base_chunk).hexdigest() != camera_stack.VANILLA_SCRIPT_SHA:
        return False
    if camera_enabled():
        try:
            want_cam = camera_stack.load_module()
        except camera_stack.CameraError:
            return False
        if mods.get("camera") != want_cam:
            return False
    return True


def build():
    """编 HellBox 核心：底子 = 游戏当前启动包（原版 / QoL / Dive Harder，见 base_state），我们的脚本接在它的脚本后面；
    OUT_PATCH = 只含我们改的那几个资源的补丁，盖在当前启动包上。"""
    check_boot()
    st = base_state()
    if st["problem"]:
        raise RuntimeError(st["problem"])
    base = st["data"]
    raw, size = decompress(base)
    assert size <= len(raw)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    replace, eight_ok = eight_replacements(raw[:size])
    with open(EIGHT_CAPABLE_FILE, "w", encoding="ascii", newline="\n") as f:
        f.write("1\n" if eight_ok else "0\n")
    replace.update({murmur64a(res.encode()): compile_lua(res, srcs, eight_capable=eight_ok) for res, srcs in patches().items()})
    import better_icons
    raw_replace = better_icons.package_replacements(raw[:size])
    new_raw = rebuild(raw[:size], replace, raw_replace)
    if camera_enabled():
        new_raw = stack_camera(new_raw)
    data = compress(new_raw, len(new_raw))
    write(OUT, data)
    import patch_files
    write(OUT_PATCH, patch_files.diff_patch(base, data))
    with open(OUT_BASE, "w", encoding="utf-8", newline="\n") as f:
        f.write(f"{st['bundle']} {st['sha']}\n")
    _write_stamp()
    print(T('已生成 {0}（原始数据 {1} -> {2} 字节{3}）', OUT, size, len(new_raw), '，含分屏模块' if camera_enabled() else ''))
    return OUT


def game_running():
    """游戏开没开着（gameproc.py，全 HellBox 只这一份）。"""
    return gameproc.game_running()


def only_patched_differ(game):
    """game 和原版备份相比，是否只有 PATCHES 里的脚本不同（= 装的是旧版本的 mod）。"""
    g, gs = decompress(game)
    b, bs = decompress(read(BACKUP))
    g, b = g[:gs], b[:bs]
    pg, pb = parse(g), parse(b)
    if [(t, n) for t, n, _ in pg] != [(t, n) for t, n, _ in pb]:
        return False
    patched = {murmur64a(res.encode()) for res in PATCHES} | {CAMERA_RES}
    for (t, n, vg), (_, _, vb) in zip(pg, pb):
        if [g[o:o + s] for _, o, s in vg] != [b[o:o + s] for _, o, s in vb] and not (t == LUA and n in patched):
            return False
    return True


def is_vanilla(path):
    try:
        return hashlib.sha256(read(path)).hexdigest() == VANILLA_BUNDLE_SHA256
    except OSError:
        return False


def share_backup():
    """本地备份和共用备份互相补齐（只搬核对过是原版的）。返回有没有可用的原版备份。"""
    try:
        shared = shared_backup(BUNDLE_NAME)
        if not os.path.exists(BACKUP) and is_vanilla(shared):
            os.makedirs(os.path.dirname(BACKUP), exist_ok=True)
            safe_copy(shared, BACKUP)
        if os.path.exists(BACKUP) and not os.path.exists(shared) and is_vanilla(BACKUP):
            os.makedirs(os.path.dirname(shared), exist_ok=True)
            safe_copy(BACKUP, shared)
    except (OSError, RuntimeError):
        pass
    return os.path.exists(BACKUP) and is_vanilla(BACKUP)


def has_vanilla_backup():
    return share_backup()


def open_steam_verify():
    """让 Steam 检查并修复 HELLDIVERS 的游戏文件（改过的文件会重新下载原版）。"""
    os.startfile(f"steam://validate/{STEAM_APP_ID}")


def contents_dir():
    return os.path.join(game_dir(), "contents")


def old_whole_file(game):
    """游戏原文件是以前「整份替换」装法装的 HellBox（或录制器的核心）：只有我们改的脚本和原版不同。"""
    if os.path.exists(OUT) and game == read(OUT):
        return True
    return os.path.exists(BACKUP) and only_patched_differ(game)


def status():
    """返回 "on"（已装当前 mod）/ "old"（已装旧版 mod）/ "off"（没装 HellBox）/ "unknown"（对不上）。
    2026-11-20 HD1-036 起装的是补丁：HellBox 的补丁在、游戏读得到、内容是最新编的才算 "on"。
    2026-11-21 HD1-038 起补丁盖在游戏当前启动包上（原版 / QoL / Dive Harder），底子换了也算旧版。
    以前整份替换装的老用户算 "old"（关游戏后自动重装，换成补丁装法）。"""
    import patch_files
    share_backup()
    # 2026-11-21 HD1-038：不再只认原版。装了 QoL（9e13 被换掉）、Dive Harder（启动包换成它的）都照常装，
    #   HellBox 跟着游戏当前启动包走（base_state）。只有认不出启动包 / 里面已经有 HellBox 才算 "unknown"。
    st = base_state()
    if st["old_whole"]:
        return "old"
    if st["problem"]:
        return "unknown"
    contents = contents_dir()
    bundle = st["bundle"]
    hb_slots = _hellbox_core_slots(contents, bundle)
    if not hb_slots:
        # 我们的核心补丁在别的包上（装上 / 卸掉 Dive Harder 以后启动包换了）→ 旧版，关游戏后自动挪到现在的启动包上
        if any(b != bundle and _hellbox_core_slots(contents, b) for b in patch_files.ours("core")):
            return "old"
        return "off"
    # 存在重复的 HellBox 核心槽位（历史冲突遗留）→ 旧版，关游戏后自动合并清理
    if len(hb_slots) > 1:
        return "old"
    slot = hb_slots[0]
    if not patch_files.reachable(contents, bundle, slot):
        return "old"
    # 补丁不是最新编的 / 底子换了（装上或卸掉 QoL）→ 旧版（关游戏后自动重装）；
    # 若仅 BOOT_ID 被 BridgeCore / 桥接工坊叠加了外部模块，_core_patch_matches() 仍判最新并同步记录，不重装不新建 patch_N
    if not os.path.exists(OUT_PATCH) or not base_matches():
        return "old"
    if not patch_files.current(contents, bundle, data=read(OUT_PATCH)):
        if not _core_patch_matches(contents, bundle, slot):
            return "old"
        try:
            patch_files.adopt(contents, bundle, slot, "core")
        except OSError:
            pass
    # 2026-11-15：新版 HellBox 盖在旧文件夹上时，out 还是旧的那次编译，以前就报「已装好」不更新。
    # 源码比上次编译新 = 游戏里是旧版（关游戏后 HellBox 自动更新）
    # 只看代码（改名字、指针这类设置不算：那些游戏开着也能热改，不该说「旧版」）
    if code_is_stale():
        return "old"
    # 2026-11-18 V0.98：鬼城配色没换好 / 被 Steam 验证改回去了，也当旧版（关游戏后自动重装）。只比文件大小，很快
    import ghost_maps
    if ghost_maps.stale(contents):
        return "old"
    import better_icons
    if better_icons.stale(contents):
        return "old"
    return "on"


_STAMP_VERSION = 1
_FILE_SHA_CACHE = {}


def _file_sha256(path):
    """计算文件 SHA256，按 (path, size, mtime_ns) 做进程内缓存，轮询时零重复读盘。"""
    try:
        st = os.stat(path)
    except OSError:
        return None
    key = os.path.normcase(os.path.abspath(path))
    sig = (st.st_size, st.st_mtime_ns)
    hit = _FILE_SHA_CACHE.get(key)
    if hit is not None and hit[0] == sig:
        return hit[1]
    try:
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(65536), b""):
                h.update(chunk)
        digest = h.hexdigest()
    except OSError:
        return None
    _FILE_SHA_CACHE[key] = (sig, digest)
    return digest


def _code_source_paths():
    """参与核心脚本编译的全部代码文件（不含指针颜色等可热改的用户设置文件）。"""
    srcs = [s for paths in patches().values() for s in source_files(paths)]
    srcs += [
        os.path.abspath(__file__),
        os.path.join(HERE, "better_icons.py"),
        hellbox_options.__file__,
        hellbox_hop.__file__,
        hellbox_perf.__file__,
    ] + list(EIGHT_FILES)
    # 2026-11-19：分屏换了新的（作者新版 / 我们改镜头；2026-11-21 起看 runtime.luac 和 camera_stack.py）也算旧版，否则一直显示已装好、游戏里还是旧分屏
    if camera_enabled():
        srcs += [CAMERA_LUAC, camera_stack.__file__]
    return srcs


def _hash_paths(h, paths):
    seen = set()
    for p in paths:
        if not p:
            continue
        ap = os.path.abspath(p)
        k = os.path.normcase(ap)
        if k in seen:
            continue
        seen.add(k)
        digest = _file_sha256(ap)
        try:
            label = os.path.relpath(ap, HERE).replace("\\", "/").lower()
        except ValueError:
            label = k
        h.update(f"{label}={digest or 'MISSING'}\n".encode("utf-8"))


def _code_fingerprint():
    h = hashlib.sha256()
    h.update(f"v={_STAMP_VERSION}\npublic={int(is_public())}\ncamera={int(camera_enabled())}\n".encode("utf-8"))
    for res, plist in sorted(patches().items()):
        h.update(f"patch:{res}={'|'.join(plist)}\n".encode("utf-8"))
    _hash_paths(h, _code_source_paths())
    return h.hexdigest()


def _full_fingerprint(code_fp=None):
    h = hashlib.sha256()
    h.update(f"code={code_fp or _code_fingerprint()}\n".encode("utf-8"))
    _hash_paths(h, config_paths())
    return h.hexdigest()


def _read_stamp():
    try:
        with open(OUT_STAMP, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else None
    except (OSError, ValueError):
        return None


def _write_stamp():
    code_fp = _code_fingerprint()
    full_fp = _full_fingerprint(code_fp)
    payload = json.dumps({"v": _STAMP_VERSION, "code": code_fp, "full": full_fp}, indent=2) + "\n"
    safe_write.write_text(OUT_STAMP, payload)


def code_is_stale():
    """编好的脚本比 MOD 代码旧（新版 HellBox 盖在旧文件夹上、还没重新装过）。不看设置文件。
    2026-12-09：改按内容指纹（OUT_STAMP）比对，避免 UTC 打包 ZIP 解压后源码 mtime 早于本地旧产物而漏判。"""
    if not os.path.exists(OUT):
        return False
    stamp = _read_stamp()
    if not stamp or stamp.get("v") != _STAMP_VERSION:
        return True
    return stamp.get("code") != _code_fingerprint()


def out_is_stale():
    if not os.path.exists(OUT) or not os.path.exists(OUT_PATCH) or not base_matches():
        return True
    stamp = _read_stamp()
    if not stamp or stamp.get("v") != _STAMP_VERSION:
        return True
    return stamp.get("full") != _full_fingerprint()


# 2026-11-19 发行抢先版（用户定）：第一次开核心时弹窗选要不要备份 45 个原版地图包（约 1.3GB）。
#   选了记在 %APPDATA%/…/hellbox/map-backup.txt（1 = 备份，0 = 不备份）；已经有地图备份的老用户当作选了备份、不再问。
#   不备份：装得快，恢复原版时地图包还不回去，要 Steam 验证游戏文件完整性（启动脚本的小备份 2.5MB 照旧都留）。
PROGRESS = None  # HellBox 设成回调：装的时候报「鬼城地图：几 / 45」


def _map_choice_path():
    import ghost_maps
    return os.path.join(ghost_maps.GAME_DIR, "map-backup.txt")


def map_backup_choice():
    """True = 备份地图包，False = 不备份，None = 还没选过（也没有地图备份）。
    2026-11-20 HD1-036 起鬼城配色也是补丁，地图原文件不动、不用备份：永远不再问（返回 False）。"""
    return False
    try:
        v = read_text(_map_choice_path()).strip()
        if v in ("0", "1"):
            return v == "1"
    except OSError:
        pass
    import ghost_maps
    return True if ghost_maps.has_backup() else None


def set_map_backup_choice(on):
    p = _map_choice_path()
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8") as f:
        f.write("1" if on else "0")


def install():
    if game_running():
        raise RuntimeError("游戏正在运行，请先关闭游戏。")
    check_boot()  # 启动配置指向的包不在：说清楚、什么都不动
    st = status()
    if st == "unknown":
        raise RuntimeError(base_state()["problem"] or tr(BASE_BAD_MSG))
    import patch_files
    contents = contents_dir()
    if base_state()["old_whole"]:
        # 2026-11-20 HD1-036：以前整份替换装的，先把原文件换回原版，再改用补丁
        share_backup()
        if not (os.path.exists(BACKUP) and is_vanilla(BACKUP)):
            raise RuntimeError("以前的 HellBox 是整份换游戏文件装的，现在改成补丁装法，要先换回原版文件，但没找到原版备份。"
                               "请在 Steam 里验证游戏文件完整性，再打开「核心」。")
        safe_copy(BACKUP, game_bundle(), to_game=True)
    if not os.path.exists(BACKUP) and is_vanilla(game_bundle()):  # 原版脚本包的小备份（2.7MB）：录制器、老用户换回原版要用
        os.makedirs(os.path.dirname(BACKUP), exist_ok=True)       # （2026-11-21 起只备份原版；装了 QoL 时不把 QoL 的当原版存）
        safe_copy(game_bundle(), BACKUP)
        print(T('已备份原版到 {0}', BACKUP))
        share_backup()  # 也放一份到共用备份
    if out_is_stale():
        build()
    bundle = base_state()["bundle"]
    # 2026-11-30：兼容 BridgeCore / HD1桥接工坊 ——
    #   1) 扫描并保留外部 BridgeCore 模块（captain / recorder / enemy / optimization 等），无损叠回 BOOT_ID；
    #   2) 识别已有的 HellBox 核心槽位并原地更新（force_slot），绝不再新建递增的 patch_N；若历史冲突残留多个，顺手清理。
    ext_mods = scan_external_bridge_modules(contents, bundle)
    deploy_data = _apply_external_bridge_to_patch(read(OUT_PATCH), ext_mods)
    existing = _hellbox_core_slots(contents, bundle)
    reachable_existing = [s for s in existing if patch_files.reachable(contents, bundle, s)]
    target_slot = reachable_existing[0] if reachable_existing else None
    used_slot = patch_files.put(contents, bundle, deploy_data, "core",
                                still_ok=lambda: not game_running(), force_slot=target_slot)
    for extra_slot in reversed(existing):
        if extra_slot != used_slot:
            try:
                patch_files.drop_slot(contents, bundle, extra_slot, still_ok=lambda: not game_running())
            except OSError:
                pass
    # 2026-11-21 HD1-038：启动包换过（装上 / 卸掉 Dive Harder）→ 留在旧启动包上的核心补丁拿掉（不碰别人的）
    for old in list(patch_files.ours("core")):
        if old != bundle:
            try:
                _remove_core_slots(contents, old, still_ok=lambda: not game_running())
            except OSError:
                pass  # 旧启动包连同补丁被别人删了之类：不影响这次装
    # 2026-11-18 V0.98 鬼城：45 个地图包里的配色换成带 ghost_town 的（2026-11-20 起也是补丁，见 ghost_maps.py）
    import ghost_maps
    ghost_maps.install(contents, still_ok=lambda: not game_running(), progress=PROGRESS)
    # 「更好的战略配备」自定义天赋/手雷图标补丁（3be0bb8b566a8fe0 / 21f858a58ab6cce7，仅约 41KB）
    import better_icons
    better_icons.install_icons(contents, still_ok=lambda: not game_running())
    patch_files.tidy_all(contents)
    try:
        write_live_options()
    except OSError:
        pass
    print("已安装到游戏目录。")


def drop_room_status():
    """删掉游戏回报的房间状态 room-status.txt（只这一个文件）：脚本换回原版后没人再更新它，留着下次开游戏会被当成真房间名。"""
    if not os.environ.get("APPDATA"):
        return
    try:
        os.remove(places.hb("room-status.txt"))
    except OSError:
        pass


def _remove_core_slots(contents, bundle, still_ok=lambda: True):
    """移除 bundle 上所有 HellBox 核心补丁槽位；如果某个槽位被 BridgeCore 叠加了外部模块（如 captain），
    剥离 HellBox 脚本与分屏，仅原地保留干净的外部 BridgeCore BOOT_ID 补丁，不破坏第三方桥接。"""
    import patch_files
    hb_slots = _hellbox_core_slots(contents, bundle)
    if not hb_slots:
        patch_files.take_out(contents, bundle, still_ok=still_ok)
        return
    for slot in reversed(hb_slots):
        p = patch_files.path_of(contents, bundle, slot)
        info = _inspect_patch_file(p)
        ext_mods = {}
        if info and info["has_boot"] and info["boot_modules"] and info["boot_base"]:
            if hashlib.sha256(info["boot_base"]).hexdigest() == camera_stack.VANILLA_SCRIPT_SHA:
                exclude = {"camera"} if camera_enabled() else set()
                ext_mods = {k: v for k, v in info["boot_modules"].items() if k not in exclude}
        if ext_mods and info.get("props") is not None and info.get("boot_meta") is not None:
            flags, lang, header4, ss = info["boot_meta"]
            new_chunk = camera_stack.compose_boot(info["boot_base"], ext_mods)
            new_blob = struct.pack("<I", len(new_chunk)) + header4 + new_chunk
            keep_patch = patch_files.make_patch(info["props"], {_BOOT_KEY: (flags, [(lang, new_blob, ss)])})
            patch_files.replace_foreign(contents, bundle, slot, keep_patch, still_ok=still_ok)
        else:
            patch_files.drop_slot(contents, bundle, slot, still_ok=still_ok)


def restore():
    if game_running():
        raise RuntimeError("游戏正在运行，请先关闭游戏。")
    import patch_files
    contents = contents_dir()
    # 2026-11-20 HD1-036：拿掉我们的补丁（上面还有别的工具的补丁就换成空补丁占位，不留洞）
    # 2026-11-21 HD1-038：核心补丁可能在 9e13 或 Dive Harder 的启动包上，记录里我们的都拿掉
    # 2026-11-30：兼容 BridgeCore 原地叠加的槽位，卸掉 HellBox 同时保留外部桥接模块
    for bundle in set(patch_files.ours("core")) | {BUNDLE_NAME, core_bundle()}:
        try:
            _remove_core_slots(contents, bundle, still_ok=lambda: not game_running())
        except OSError:
            pass
    # 原文件不是原版时，只有「以前整份替换装的 HellBox」才照备份换回；装了 QoL（它换掉的 9e13）等别人的文件一个字节不动
    game = read(game_bundle())
    if hashlib.sha256(game).hexdigest() != VANILLA_BUNDLE_SHA256 and old_whole_file(game):
        if not os.path.exists(BACKUP):
            raise RuntimeError("没有找到原版备份，没法还原（可以用 Steam 验证游戏文件完整性）。")
        if not is_vanilla(BACKUP):
            raise RuntimeError("备份的文件不是原版，没有用它还原。请用 Steam 验证游戏文件完整性。")
        safe_copy(BACKUP, game_bundle(), to_game=True)
    import ghost_maps  # 鬼城：拿掉配色补丁；以前整份换过的地图包照备份拷回去
    _n, left = ghost_maps.restore(contents)
    import better_icons
    better_icons.remove_icons(contents, still_ok=lambda: not game_running())
    patch_files.tidy_all(contents)
    drop_room_status()
    print("已还原原版文件。")
    return left  # 没有备份、还不回去的地图包个数（装的时候选了不备份）：HellBox 提示去 Steam 验证


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "build"
    if cmd == "restore":
        restore()
    elif cmd == "install":
        install()
    elif cmd == "status":
        print(game_dir())
        print(status())
    else:
        build()


if __name__ == "__main__":
    main()
