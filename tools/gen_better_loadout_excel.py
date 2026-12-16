# -*- coding: utf-8 -*-
"""
「更好的战略配备」全量改动对比表生成脚本（与代码同步维护）。

用法：
    python tools/gen_better_loadout_excel.py
    python tools/gen_better_loadout_excel.py --out path/to/output.xlsx

设计原则：
  - 所有改动项集中定义在本文件的数据表中，后续每次平衡更新只需修改对应条目并重新运行，
    即可一键重新生成格式统一的 Excel 对比表（自动标出最新版本改动行）。
  - 版本号自动从 hellbox/app.py 读取，确保与发行包版本号完全一致。
"""
import argparse
import datetime
import os
import re
import sys

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DEFAULT_OUT = os.path.join(ROOT, "更好的战略配备改动对比表.xlsx")


def read_app_version() -> str:
    app_py = os.path.join(ROOT, "hellbox", "app.py")
    try:
        with open(app_py, encoding="utf-8") as f:
            m = re.search(r'^VERSION\s*=\s*"([^"]+)"', f.read(), re.M)
        if m:
            return m.group(1)
    except OSError:
        pass
    return "V1.19.3"


CURRENT_VER = read_app_version()
BUILD_DATE = datetime.date.today().strftime("%Y-%m-%d")

# 列定义：编号 | 子类 | 名称 | 标识 | 原版数值/机制 | 更好的战略配备（当前） | 与原版的核心区别 | 更新版本 | 备注
HEADERS = [
    "编号",
    "分类",
    "装备 / 机制名称",
    "英文 / 内部标识",
    "原版数值与机制",
    "更好的战略配备（当前）",
    "相对原版的核心区别",
    "更新版本",
    "备注 / 设计意图",
]

COL_WIDTHS = [9, 14, 22, 28, 34, 42, 34, 11, 28]

# ---------------------------------------------------------------------------
# 版本更新记录（每次平衡调整时在顶部追加）
# ---------------------------------------------------------------------------
CHANGELOG = [
    (
        CURRENT_VER,
        BUILD_DATE,
        "破裂者/雷鸣平衡微调 + 拾荒者换弹/回血缩放 + 装填大师脱手 5s 自动换弹",
        "1) SG-225「破裂者」：移除满级飞镖弹的「不可阻挡（unstoppable）」穿透属性，拉齐主武器间生态定位；\n"
        "2) M-25「雷鸣」迫击炮：升级后单弹匣由 4 轮（12 枚）调整为 3 轮（9 枚），未升级（2 轮 / 6 枚）保持不变；\n"
        "3) 拾荒者（perk_scavenger）：新增「换弹速度」与「回血速度」（被动自回 + REP-80/天使治疗，绝不放大倒地失血）与血量等全属性同步按 85% 起手 + 每样本 +3%（无上限）缩放，无样本地图固定 110%；\n"
        "4) 装填大师（perk_reload_master）：新增脱手自动换弹被动——未拿在手中的个人武器（主/副/支援，不含载具）满 5 秒自动消耗备弹换满弹（多弹武器需剩余弹量 <50%，切回手里重置计时）。",
    ),
    (
        "V1.20.10",
        "2026-12-11",
        "怪物平衡巡逻重做：威胁分预算制整队替换 + 警报闪退与自由选图修复",
        "1) N12～N15 三族巡逻队升级为「威胁分预算制整队替换」：人数区间随机（N12 3~5 / N13 4~6 / N14 4~6 / N15 5~7 只）配威胁分上下限窗口（7~12 / 9~15 / 10~18 / 13~21 分），每队必带 1~2 只随机警报员（虫族侦查/先驱/暗影、生化班长/带盾、光能看守者/黑曜石），中型头目（25%~50%）与重型（N14 15% / N15 25%）改为概率抽取并加装排队+在场双重同屏安全帽（单人最多 1 只 / 多人最多 2 只），余位从实战非重型池按预算补齐；生化步兵战车巡逻严格保持 max_spawned=1 + 轻量步坦护卫，杜绝多盾哥/多坦克扎堆；\n"
        "2) 修复 N12～N15 警报波次缺少 distance/delay 与 duration 层级错误导致的拉警报闪退；修复 HellBox 自由选图（Autohost）下巡逻增强未生效的问题。",
    ),
    (
        "V1.20.8",
        "2026-12-10",
        "怪物平衡全面升级：全池随机协同巡逻 + N12～N15 警报与报复波次重做",
        "1) 取消多人全局 1.25× 敌军移速，保留原版机动节奏；\n"
        "2) N12～N15 三族巡逻队升级为「1 固定头目 + 全非重型兵种等概率随机抽取（不与原巡逻重复）」，梯次为 N12=1+1、N13=1+2、N14=1+4、N15=1+1重甲+4随机（虫族巨兽/生化首领/光能决策者），配合同点内环紧刷、同步起步弹性队列与遇敌全队联动相互掩护（修复原版生化巨型者巡逻罚站），上限协同抬至 30/33/38/42 且警报期让路防卡重甲；\n"
        "3) 重做 N12～N15 正常关卡警报（EncounterSettings）与报复打击（ObjectiveGenocideComponent）三族波次（保留 N1～N11 100% 原版、正式拉开 N12 与 N11 差距）：重甲核心按 1~2→2→2~3→3 梯次递增，带回全族中轻甲火力/游击兵种协同配伍，告别 4 首领/10 指挥官/5 决策者纯堆怪。",
    ),
    (
        "V1.19.8",
        "2026-12-03",
        "静默协议隐身修复 + 闪退 / 不出怪修复",
        "1) 静默协议（来自 半糖（HalfSugar），PR #4）：隐身期间玩家在游戏里被标记为不可被索敌并同步给联机玩家，已有仇恨的敌人和附近新刷出的敌人都不再锁定隐身玩家，破隐后恢复；不撤销已发射的弹丸和已开始的攻击；\n"
        "2) 静默协议：接近破隐改为距敌军身体/车体碰撞边缘 2 米内持续 3 秒（原为距敌军中心 2 米），大型首领与敌方坦克贴身时也会正常触发；\n"
        "3) 修复恢复字体时把 current_font 置空导致的界面闪退；\n"
        "4) 修复单只刷怪失败时排队计数泄漏导致数据修改 / 障碍地形下整局不出怪的问题，房主端每秒对账刷怪队列；\n"
        "5) 修复 3 颗手雷改动导致满弹药仍被判为未满（弹药箱与队友补给包可无限拾取）；\n"
        "6) SH-32 定向动能护盾护甲提升修正为说明中的 +25%（原先叠乘两次约 +56%），关模式后正确还原；\n"
        "7) AD-334 护卫犬开火修复改用原版正确的状态编号（奔跑拉扯保持锁定、枪口夹角与视线遮挡停火现在真正生效）；\n"
        "8) 静默协议（联机）：战备冷却期间每 2 秒的同步不再反复打破远端玩家隐身，只有新扔出战备才破隐；扶起倒地队友破隐在房主端生效；\n"
        "9) 重型护甲 / 阵地核心：被装 HellBox 的队友误伤时减伤不再叠乘两次；\n"
        "10) 进入试炼场时全部武器 / 天赋 / 敌军改动自动还原原版，回到普通关卡自动恢复；局内关闭 HellBox 时机动车驾驶证加速与激光瞄准射程也还原；\n"
        "11) 随机配装 / 房主随机天赋：原版与更好的战略配备统一使用同一次抽取结果，不再出现双天赋或丢天赋；快开时只有确实使用随机配装才沿用上次抽取；\n"
        "12) 房主定配装支持固定阵地核心 / 拾荒者 / 轨道火力权限；房主锁定天赋不再覆盖玩家自己保存的预设；\n"
        "13) 选装备界面中途关闭模式后切预设不再报错闪退；\n"
        "14) 联机客机使用焚化炉 / 重步者喷火器也能叠到第 2 层燃烧；\n"
        "15) 轨道火力权限补全近距离空中支援导弹、雷鸣弹幕、飞弹弹幕、撕裂者导弹；\n"
        "16) 其他：光能者刺杀目标路径修正（吃血量与移速加成）、多人敌军移速补入生化人班长与机枪兵、跳跃背包屏幕上边缘判定修正、联机时队友炮台不再每帧重建射线、本机分屏 2P 换弹键不再触发 1P 装填大师、无后座力步枪穿透加只读保护、客机关闭 HellBox 后鬼城灯光恢复原版；\n"
        "17) 静默协议联机：隐身状态由本人电脑同步给队友，队友视角的 CD 不再显示「已隐身」而本人其实没隐身，房主那边敌人认不认得出也跟本人一致；\n"
        "18) 选装备界面：开着更好的战略配备时，房主锁定 / 随机配装也照新界面显示（带副武器和手雷），不再变回原版界面；\n"
        "19) 选装备界面：队友那一栏也按房主规则显示锁和 ???（只对跟着房主规则的 HellBox 队友；原版玩家照原样）。",
    ),
    (
        "V1.19.7",
        "2026-12-02",
        "回放公共视角 / HUD 点击跟随修复 + 静默协议/激光瞄准/阵地核心/拾荒者调整",
        "1) 回放默认启用「公共视角」（原游戏同屏视角）：原版同屏局与部分分屏局直接复用原版 camera_target 活跃目标（含载具/空投/撤离机），不会被单飞分屏队友拉去荒野；全员分屏时优先锚定录像拥有者 / 1 号位，近距队友自动并入同屏并轻度动态拉高镜头（17m→28m），全员分散则直接跟住 1 号位 / 录像拥有者；\n"
        "2) 底栏新增「公共视角 / 跟随 P1..P13」一键切换按钮与快捷键 V，保留 WASD 切人跟随；单人跟随乘载具时优先跟载具并过滤分屏倒车暗号防止抖动；\n"
        "3) 修复回放中点击底部玩家 HUD 卡片无反应的问题：改为直接读取原版 Hud.hud_info 实时计算精确面板矩形（修正高度 +29 偏差与收起态底栏误拦截），支持原版 4 人与 13 人 4×4 排布，跟随模式下当前跟随卡片常驻细黄框、悬停高亮提示；\n"
        "4) 静默协议（原「我很神秘」）：破隐后前 1.5 秒 +100% 改为仅对潜兵武器伤害生效；消音「忍者」冲锋枪改为 5 秒滑动窗口内累计造成伤害超过 3 秒即破隐；\n"
        "5) 激光瞄准模块：改为对 LAS-13「三叉戟」完全不生效（不提供激光线/绿战备标靶/暴击/射程加成）；\n"
        "6) 阵地核心：修复反步兵屏障（铁丝网）与地雷离开 30m 范围再返回后失去加成的 Bug；A/RX-34 轨道炮炮台在阵地核心加成时可反重甲；新增激活中的有血量守卫任务目标（火箭发射/钻机/护送列车，不含人质）30m 内同步提供 +25% 阵地加成；修复队友视角（尤其是携带小蜜蜂无人机时）HUD 阵地核心 +25%/-25% 显示错位；\n"
        "7) 拾荒者：新增每拾取 1 个样本移动速度 +1%（移速上限 +15%，之后继续拾取仅增加伤害）；\n"
        "8) NUX-223 地狱火炸弹：开启激活后不能被打坏成哑弹，被打坏将直接引爆；\n"
        "9) 手持烟雾手雷：彻底修复 3s 失效后仍残留 14s 视觉烟雾的 Bug（跳过 gameobject_smoke_area 内置 C++ 14s 粒子节点，不影响烟雾炮击 12s）。",
    ),
    (
        "V1.19.6",
        "2026-12-02",
        "联机读天赋防闪退修复 + 电弧霰弹/静默协议/长柄镰/雷鸣/定向盾/重甲调整与多项修复",
        "1) 修复队友进房读取不存在的 player_mission.perk_index 导致的原生 0xC0000005 闪退，并为全量 GameObject:get() / game_object_field() 补充字段存在校验；\n"
        "2) AC-5 电弧霰弹枪：无视军团士兵班长正面盾牌，伤害提升至 75% 蓄力（305），射程与扇区按 60% 蓄力结算（44°、未升 5.6m / 满升 7.4m）；\n"
        "3) 静默协议（原「我很神秘」）：更名为「静默协议」，敌军发现判定改为 2 米内持续 3 秒才显形；仅开枪、丢出战备球、扶人（及受击/乘载具/倒地）破隐，且消音「忍者」冲锋枪开枪不破隐；新增破隐后前 1.5 秒所有伤害 +100%（×2）；\n"
        "4) 新增三大天赋与专属军事剪影图标：阵地核心（绿战备 30m 圈内自身攻/防/移速 +25%、对应防御塔攻/防/范围 +25%、非防御塔绿战备仅伤害 +25%，圈外自身与 30m 外防御塔对应属性 -25%）、拾荒者（初始个人全伤害 70%，每捡 1 样本 +5%）、轨道火力权限（全部红战备伤害 +25%）；\n"
        "5) M-25「雷鸣」迫击炮：还原回原版满级 4 轮（12 枚）单弹匣容量；\n"
        "6) SH-32 定向动能护盾护甲提升削弱为 +25%（×1.25）；重型护甲减伤调整为 25%（受到伤害 ×0.75）；\n"
        "7) LAS-5「长柄镰」调整为方案 B：随热量线性增伤 1.15x→1.85x，开火转向速度 0.35→0.45；机甲换弹彻底禁火对应手臂（另一臂可正常开火）；修复冲锋枪用战备后近战变肘击、修复轨道激光绕防空炮/坦克转圈。",
    ),
    (
        "V1.19.5",
        "2026-12-01",
        "武器/烟雾弹平衡微调、烟雾视觉同步消失与选图任务增强",
        "1) AC-5 电弧霰弹枪免蓄力瞬发由 25% 回调至 50% 蓄力与伤害（伤害 115→210、扇区 30°→40°、射程 3.5/4.25m→5.0/6.5m）；\n"
        "2) RL-112 无后座力步枪与 MLS-4X 突击队单人换弹时间由 4s 缩短至 3.5s；\n"
        "3) 手持烟雾手雷持续时间调整为 3s，并修复烟雾失效后视觉粒子/模型残留的问题（到期同步销毁烟雾粒子，不影响烟雾炮击 12s）；\n"
        "4) 选图页修复「城市 + 首领战」无 Boss 冲突（双向置灰互斥项），新增大图「自选地图任务」（全 17 种原版任务按环境×种族自动筛选，最多 8 个，单人直接生效、联机同步装有 HellBox 的队友），并在选图小图与地形选择弹窗中实时标出任务点位、撤离点与编号任务清单。",
    ),
    (
        "V1.19.3",
        "2026-12-01",
        "天赋重做、燃烧分级、全机甲补弹与多项平衡/修复",
        "1) 重做并回归「我很神秘」（脱战且无互动8s隐身、奔跑/飞扑等移动不破隐、仅战斗/互动/受击或5m贴脸破隐、HUD战备同款CD贴图）；\n"
        "2) 精准呼叫被复制蓝战备CD延长至125%；\n"
        "3) 装填大师开放全部机甲双臂独立补弹（优先补剩余比例最少的一臂，每臂1格补给，HUD改为M25同款枪械颜色填充无文字）；\n"
        "4) 分级燃烧系统（毒100DPS基准：常规我方火1层200DPS=毒2x；焚化炉/重步者最多3层300DPS=毒3x；敌军火恢复原版不秒人）；\n"
        "5) 长柄镰基础出伤+50%并随热量最高再×2（满热超过镰刀）；电弧霰弹枪改为75%蓄力瞬发；RL-112改为不可阻挡穿透直线含坦克；M-25雷鸣满级单弹匣从4轮削为3轮（12→9枚）；\n"
        "6) 黑曜石机甲弹药减半（250→125/臂）；步行者机甲机枪加手枪穿甲；重步者喷火直喷250→350；\n"
        "7) 手持烟雾手雷持续压至4s（保留3颗，不误伤烟雾炮击）；修复护卫犬奔跑/转向空射与丢锁；忍者冲锋枪新增消音偷袭不惊动同组机制；\n"
        "8) 内置敌军增强：多人(≥2人)全敌军移速+25%、军团士兵扔雷力气+50%且射程15m、虫族N12+巡逻队附加1指挥官+3精英(上限9→22)、光能全员血量+25%；\n"
        "9) 稳定性与指针优化：自定义指针恢复旧版硬件贴图补丁模式（彻底根除开机0xC0000005闪退，且关闭HellBox后仍保留）；修复直接退主菜单跨局进图残留悬空Unit指针闪退。",
    ),
    (
        "V1.19.2",
        "2026-11-30",
        "「更好的战略配备」基础重做版上线",
        "副武器/手雷槽位独立分离、6项天赋重做与新增（激光瞄准/重甲/有力臂膀/精准呼叫/装填大师/机动车驾驶证）、32项主武器/支援武器/背包/载具/炮台/战备重做、真隐身烟雾、手榴弹3颗上限、冲锋枪单手快拔军刀、轨道激光锁任务建筑。",
    ),
]

# ---------------------------------------------------------------------------
# 各分页数据表（后续更新平衡直接在此增删改）
# ---------------------------------------------------------------------------
SHEETS_DATA = {
    "系统与通用机制": [
        (
            "SYS-01", "配装界面", "副武器与手雷槽位独立分离", "better_loadout_menu",
            "手枪类（P6/FLAM24/PLAS3）与手雷类（燃烧/晕眩/烟雾）均占用唯一的天赋槽位；无法带军刀。",
            "从天赋池剥离 6 个手枪/手雷天赋，在选装备界面独立增设「副武器」与「手雷」并排槽位；副武器新增军刀可选，严格校验 DLC/解锁。",
            "彻底解放天赋槽位，可同时自由搭配 天赋 + 副武器(含军刀) + 特殊手雷。",
            "V1.19.2", "关闭模式或进试炼场自动 100% 还原原版界面与存档。",
        ),
        (
            "SYS-02", "手榴弹", "手榴弹携带上限", "InventoryComponent",
            "所有手榴弹携带上限 2 颗，出生/补给均补至 2 颗。",
            "携带上限提升至 3 颗，出生与弹药补给均补满 3 颗（HUD 图标沿用原版显示）。",
            "单次携带量 +50%（2 → 3 颗）。",
            "V1.19.2", "配合手持烟雾雷 3s 压缩，保留 3 颗不削弱补给包自用。",
        ),
        (
            "SYS-03", "手榴弹", "手持烟雾手雷", "equipment_grenade_smoke",
            "烟雾区域持续 12 秒，半径 6m；原版烟雾无法彻底阻断敌军索敌与警报。",
            "烟雾内触发真·隐身（完全屏蔽敌军索敌与拉警报），将手持烟雾手雷生成的烟雾持续时间压缩至 3 秒，跳过 gameobject_smoke_area 内置 C++ 14s 粒子节点并在 3s 到期同步销毁可控烟雾粒子；保留 3 颗。",
            "真隐身 + 持续 12s → 3s 且彻底根治 14s 视觉残留；不影响轰鸣者烟雾炮击的 12s。",
            "V1.19.7", "保留战术过点/扶人/拆终端能力，避免无限隐身与烟雾视觉残留。",
        ),
        (
            "SYS-04", "状态机制", "分级燃烧系统（毒气基准）", "StatusSettings.burn",
            "small_burn=12×2s、regular_burn=24×5s、heavy_burn=100×2s；原版按剩余时间覆写，存在“弱火吞强火”Bug；剧毒 heavy_poison_damage=100 DPS×5s。",
            "以毒气 100 DPS×5s 为基准：\n• 我方常规火（除焚化炉/重步者外）：1 层，100 DPS×5s（毒的 1 倍，持续 5 秒）；\n• 焚化炉 & 重步者喷火器：最多叠 2 层（0.25s 冷却），100→200 DPS×5s（满层毒的 2 倍，重步者与焚化炉一致）；\n• 敌军火焰：完全保持原版数值与原版逻辑（24/100 DPS）。",
            "我方常规火 = 1× 毒（1层×5s）、焚化炉/重步者 = 最高 2 层（2× 毒×5s），按最高伤保留；敌军火不再秒人。",
            "V1.19.3+", "同时修复了原版弱火覆盖强火与 add_status 命令名问题。",
        ),
        (
            "SYS-05", "武器手感", "无刺刀全武器瞬拔军刀 & 冲锋枪极速切枪", "wep_saber_01 / wep_submachinegun_*",
            "无刺刀主武器与战备支援武器按近战键仅为普通枪托肘击；开火状态不可直接按近战打断挥刀；冲锋枪切副武器需正常耗时。",
            "副武器装备军刀时，所有无刺刀武器（含主武器与战备支援武器，含开火态）按近战键 0 CD 瞬切军刀挥砍并自动切回原武器（军刀挥砍横扫全部目标含友伤）；三把冲锋枪与任意副武器互切压缩至 0.04s。",
            "冲锋枪获得独有的单手副武器极速联动手感。",
            "V1.19.2", "对 SMG-45 防卫者、MP-98 骑士、SMG-34 忍者全部生效。",
        ),
        (
            "SYS-06", "任务战备", "NUX-223 地狱火炸弹", "HellbombComponent",
            "开启激活后在倒计时结束前若被打坏，会直接损毁变成哑弹而不爆炸。",
            "开启激活（is_armed）后不能被打坏成哑弹：倒计时期间若被打坏，将立即触发完整爆炸而不是损毁（未开启前被打坏仍照原版损毁）。",
            "激活后被打坏直接引爆，杜绝高难清巢/拆防空炮时地狱火变哑弹。",
            "V1.19.7", "兼容房主与联机客机同步引爆。",
        ),
    ],
    "天赋改动（10项）": [
        (
            "P-01", "原版增强", "激光瞄准模块", "perk_lasersight",
            "提供一条可见红色激光瞄准线，无其他伤害或射程加成。",
            "保留激光线；激光瞄准的敌军会被我方绿色炮台优先集火；仅对直射武器（firearm/beamweapon，对 LAS-13「三叉戟」不生效）：射程 +50%，且暴击时先结算护甲减免再对实际伤害增伤（支援战备武器 +30%、主/副武器 +10%，不改变武器穿甲破防阈值）。",
            "炮台标靶联动 + 直射武器射程 +50% + 先结算护甲减免再暴击增伤（主副+10% / 支援+30%，严守 1000 坦克重甲墙）。",
            "V1.20.3", "强化精准直射流与炮台协同定位。",
        ),
        (
            "P-02", "原版增强", "重型护甲", "perk_heavy_armor",
            "增加重甲护甲值，但附带显著冲刺移动速度惩罚（-28.6%），仍会被击倒。",
            "保留重甲护甲；冲刺移速惩罚大幅减轻至 -8%（常规慢跑不减速）；完全免疫击倒效果；最终受到的所有伤害减免 20%。",
            "冲刺仅 -8% + 免击倒 + 全局减伤 20%。",
            "V1.20.3", "适合正面抗线与近战/重火力推进。",
        ),
        (
            "P-03", "原版增强", "有力的臂膀", "perk_strong_arm",
            "手雷/战备投掷更远；近战伤害 +50；原版单次近战仅命中 1 个目标。",
            "保留远投；近战伤害在原版基础上再额外 +50（总 extra_melee_power=100）；近战受击判定增至最多同时命中 2 个目标（配合 300 伤军刀可达 400 破首领甲）。",
            "近战额外 +50 伤 + 双目标横扫判定。",
            "V1.20.3", "配合副武器军刀可砍穿 300 甲生化首领。",
        ),
        (
            "P-04", "原版增强", "精准呼叫", "perk_precision_call_in",
            "所有战备呼叫降落时间缩短 1 秒（最低 0.1s）。",
            "呼叫时间严格降低 50%；所有带冷却的蓝色补给战备（如 EAT-17、补给等）选 1 个局内自动给 2 个且独立算冷却；但受复制影响的蓝战备冷却时间延长至 125%。",
            "呼叫时间 -50% + 有 CD 蓝战备翻倍双槽 + 被复制战备 CD ×1.25（如 EAT 120→150s、补给 180→225s）。",
            "V1.19.3", "保留双倍应急爆发的同时适当约束长期持续产出。",
        ),
        (
            "P-05", "新增天赋", "装填大师", "perk_reload_master",
            "原版无此天赋；载具与机甲弹药打空无法补给，脱手武器不会自动换弹。",
            "出生主/副武器及自己呼叫落地的支援武器/弹药包直接满备弹；未拿在手中的个人武器（主/副/支援，不含载具）满 5 秒自动消耗备弹换满弹（多弹武器需剩余弹量 <50%，单发/逐发/背包/过热激光均适配，切回手中立即重置计时）；背负补给包时按 R 可为所有机甲双臂武器（EXO-44/48/51）及载具机枪/机炮/HAV主炮补弹（机甲两臂独立计费，每臂消耗 1 格补给，装填中仅当前臂禁火）。",
            "落地满备弹 + 个人武器脱手 5s 自动换弹（<50%，不影响载具）+ 全机甲双臂/载具独立补给。",
            CURRENT_VER, "兼具个人枪械金弹匣续航与载具/机甲持久补给。",
        ),
        (
            "P-06", "新增天赋", "机动车驾驶证", "perk_driver_license",
            "原版无此天赋；载具/机甲均为 1 次使用、0 秒冷却，按原版基础机动性行驶。",
            "所有载具与机甲战备使用次数 ×2（1 辆 → 2 辆），同时为原版 0 冷却载具补加防连拍冷却（机甲/装甲车 180 秒、摩托车 90 秒）；坐于载具/机甲驾驶位时：启动加速度与刹车/侧滑减速度 +100%（×2），移动速度 +50%（×1.5），且所驾驶的载具/机甲受到的所有伤害减免 20%（×0.80）；下车自动还原。",
            "全载具/机甲次数 ×2（180s/90s 冷却）+ 启停加速度 +100% + 移速 +50% + 所驾载具/机甲减伤 20%。",
            "V1.20.7", "双倍出车次数 + 合理防连拍冷却 + 驾驶位机动与生存强化。",
        ),
        (
            "P-07", "新增天赋", "静默协议", "perk_mysterious",
            "原版无此天赋。",
            "脱战 8 秒进入烟雾级隐身，踏入生效中的烟雾手雷/烟雾弹幕区域立即进入隐身（每团烟雾限触发 1 次）；距敌军碰撞边缘 2 米内持续 3 秒才会被发现；仅开枪、丢出战备球、扶人（以及乘载具/受击/倒地）破隐并重计 8 秒，消音「忍者」冲锋枪（SMG-34）改为 5 秒内累计造成伤害超过 3 秒即破隐；破隐后的前 1.5 秒潜兵武器伤害提高 100%（×2）。",
            "脱战 8s 隐身 + 进烟秒隐身 + 忍者 5s/3s 消音窗口 + 破隐前 1.5s 武器伤害 +100%。",
            "V1.20.3", "房主端同时兼容本机与联机客机潜兵。",
        ),
        (
            "P-08", "新增天赋", "阵地核心", "perk_fortress_core",
            "原版无此天赋。",
            "所有有限次数的绿色防御战备使用次数 ×2（炮台 3→6、信标 3/5→6/10、铁丝网 5→10、地雷/眩晕雷 5/10→10/20，冷却正常）。位于自己已部署绿色战备或激活中的阵地守卫任务目标（不含人质）30 米范围内时：自身攻/防/移速 +5%，对应绿色防御塔伤害/防御/范围 +25%（A/RX-34 轨道炮炮台额外反重甲，非防御塔绿战备伤害 +25%）；不在 30 米范围内则自身攻/防/移速 -10%，30 米外的己方防御塔保持原本 100% 属性不削减。HUD 实时同步 +5 / -10 状态。",
            "全有限绿战备次数 ×2 + 圈内自身 +5% / 炮台 +25%（轨道炮台反重甲）+ 圈外炮台不削减。",
            "V1.20.3", "鼓励围绕绿色防御战备与守卫任务构筑核心防线。",
        ),
        (
            "P-09", "新增天赋", "拾荒者", "perk_scavenger",
            "原版无此天赋。",
            "常规地图初始个人 7 项全属性（伤害/最大血量/回血速度/换弹速度/防御力/战备冷却效率/移速）全部按 85% 起手（开局伤害/血量/回血/换弹均 85%，承伤与战备 CD 更高）；全队每拾取 1 个样本，伤害/血量/回血速度/换弹速度/防御力/冷却效率各 +3%（5 样本回正，无上限；回血涵盖被动自回与 REP-80/天使治疗，绝不放大倒地失血）、移速 +1.5%（移除移速上限，10 样本回正），并自动为携带者回复 1 格弹药与 1 颗手雷；无样本地图固定全属性 110% 与 105% 移速。",
            "7 项全属性 85% 起手 + 每样本 +3% 伤/血/回血/换弹/防/冷却 & +1.5% 无上限移速 + 回弹回雷 + 无样本图 110%。",
            CURRENT_VER, "前期低起手、后期靠样本叠成全属性超模战神。",
        ),
        (
            "P-10", "新增天赋", "轨道火力权限", "perk_orbital_authority",
            "原版无此天赋。",
            "所有红色进攻战备造成的伤害全部增加 25%（×1.25），且爆炸内圈（center_radius）与外圈（blast_radius）半径同步增加 15%（×1.15）。",
            "全红色进攻战备伤害 +25% + 爆炸内外圈半径 +15%。",
            "V1.20.3", "强化纯红战备爆发流覆盖面积与反重甲爆心命中率。",
        ),
    ],
    "主武器改动（14项）": [
        (
            "W-01", "突击步枪", "AR-19「解放者」", "wep_assaultrifle_01",
            "伤害 75 / 暴击 100。",
            "基础伤害 100 / 暴击伤害 120。",
            "伤害 +33%，暴击 +20%。",
            "V1.19.2", "拉升基础步枪实战击杀效率。",
        ),
        (
            "W-02", "霰弹枪", "SG-8「制裁者」", "wep_shotgun_02",
            "10 颗弹丸，单颗伤害 80 / 暴击 80（800 裸伤），无穿甲。",
            "保持原版 10 颗 × 80 伤害（800 裸伤），新增小穿甲（armorpiercing=true，减 15 护甲）。",
            "原版 800 裸伤 + 新增小穿甲（破除轻中甲减伤）。",
            "V1.20.3", "保留原版伤害，补齐中远距霰弹破甲能力。",
        ),
        (
            "W-02B", "霰弹枪", "SG-8S「双重自由」", "wep_shotgun_03",
            "伤害 16×85，散布 30°，射程 13m，换弹时间 1.5s，换弹移速 1.0x。",
            "保持原版 30° 散布、85 伤害、13m 射程与 1.0x 换弹移速不变；仅将换弹时间由 1.5s 缩短至 1.3s。",
            "换弹时间 1.5s → 1.3s（无额外换弹移速加成）。",
            "V1.20.3", "轻度缓解双管霰弹枪换弹空窗期，保留原版手感。",
        ),
        (
            "W-02C", "霰弹枪", "SG-225「破裂者」", "wep_shotgun_01",
            "满级飞镖弹（Flechette）附带不可阻挡（unstoppable）穿透属性，全自动高爆且清海穿串通吃。",
            "移除满级飞镖弹的不可阻挡（unstoppable）穿透属性，其余伤害、射程、射速与弹匣容量保持原版。",
            "删除不可阻挡穿透（unstoppable）。",
            CURRENT_VER, "避免破裂者同时垄断高爆发与直线贯穿，恢复主武器间生态平衡。",
        ),
        (
            "W-03", "冲锋枪", "SMG-45「防卫者」", "wep_submachinegun_01",
            "伤害 60/70，射速 500，射程 13m，常规换弹，无单手快拔。",
            "伤害 80/90，射速 550，射程 15m，快换弹 1.2s/0.7s，换弹移速 1.5x；支持单手快拔军刀与 0.04s 极速切副武器。",
            "强化伤害、射速、15m 射程与机动快换弹。",
            "V1.20.3", "单手高机动游走定位。",
        ),
        (
            "W-04", "冲锋枪", "MP-98「骑士」", "wep_submachinegun_02",
            "伤害 60/70，备弹 6/12，射程 13m，常规换弹。",
            "伤害 70/85，备弹 8/16，射程 15m，快换弹 1.2s/0.7s，换弹移速 1.5x；支持单手快拔与极速切枪。",
            "增伤 + 备弹扩大 + 15m 射程 + 高机动快换弹。",
            "V1.20.3", "强化近中距泼水压制与持续续航。",
        ),
        (
            "W-05", "冲锋枪", "SMG-34「忍者」", "wep_submachinegun_03",
            "伤害 70/80，射程 13m，仅穿甲无穿透；原版虽名消音但打中敌人仍立刻全组转头拉仇恨。",
            "伤害 80/95，射程 16m，快换弹 1.2s/0.7s，换弹移速 1.5x；穿甲升级保留穿甲并额外获得穿透（unstoppable）；新增真正消音偷袭机制；支持单手快拔。",
            "穿甲+穿透双效 + 真正消音偷袭不惊动同组 + 16m 射程 + 快换弹 1.2/0.7s & 换弹移速 1.5x。",
            "V1.20.3", "定位为绕后清巡逻队专精武器。",
        ),
        (
            "W-06", "栓动步枪", "M2016「建构」", "wep_bolt_action_01",
            "无命中眩晕状态。",
            "命中附带冲锋枪同款小眩晕（bullet_stun，0.3s 90% 减速）。",
            "新增命中强力顿挫控制效果。",
            "V1.19.2", "提升单发打断敌军冲锋/动作的能力。",
        ),
        (
            "W-07", "激光武器", "LAS-5「长柄镰」", "wep_laserrifle_01",
            "持续光束，满级伤害 275 / 暴击 550 DPS，开火转向速度 0.35，热量只带来过热惩罚。",
            "开火转向速度提升至 0.45（0.35 → 0.45）；出伤速度随热量从 0% 升至 100% 线性增伤 1.15x → 1.85x（0% 热量 316/633 DPS → 100% 满热 509/1018 DPS，不改穿甲阈值）。",
            "开火转向 +29% + 随热量 1.15x → 1.85x 增伤，与短刀/镰刀形成清晰梯度分工。",
            "V1.19.6", "鼓励控温维持高热输出，同时改善扫射跟随手感。",
        ),
        (
            "W-08", "电弧武器", "AC-3 电弧发射器", "wep_arcrifle_01",
            "无命中眩晕；正面攻击拿盾军团士兵会被正面 140° 重盾格挡。",
            "命中附带小眩晕（bullet_stun）；攻击拿盾军团士兵（cyborg_soldier_shield）时绕过正面盾牌判定直接造成伤害。",
            "新增小眩晕 + 无视军团士兵正面盾牌。",
            "V1.19.2", "解决电弧武器对带盾班长群极度乏力的问题。",
        ),
        (
            "W-09", "精确射手", "LHO-63「野营者」", "wep_marksmanrifle_01",
            "基础伤害 325 / 暴击伤害 450（未升级 200 / 300）。",
            "基础伤害 325 / 暴击伤害提升至 900（450 → 900）。",
            "保持 325 基础伤害 + 暴击伤害翻倍至 900（+100%）。",
            "V1.20.3", "强化精准正中心直击高爆发点杀定位，同时严守 1000 坦克重甲防线。",
        ),
        (
            "W-10", "爆裂步枪", "CR-9「抑制者」", "wep_canisterrifle_01",
            "直击伤害 75/100（无穿甲），溅射 150，快速换弹 2.5s。",
            "直击伤害 175/200，直击与爆炸均获穿甲（对齐焦土），溅射伤害 250，快速换弹缩短至 1.5s。",
            "直击+溅射全面穿甲增伤 + 快速换弹 -1.0s。",
            "V1.19.2", "解决原版直击刮痧且换弹笨重的问题。",
        ),
        (
            "W-11", "等离子枪", "PLAS-1「焦土」", "wep_plasma_01",
            "仅半自动点射，快速换弹 2.5s。",
            "开启全自动射击（fully_automatic），快速换弹缩短至 1.5s。",
            "半自动 → 全自动 + 快速换弹 -1.0s。",
            "V1.19.2", "大幅缓解按鼠标疲劳并加快装填节奏。",
        ),
        (
            "W-12", "电弧武器", "AC-5 电弧霰弹枪", "wep_arcshotgun_01",
            "需长按蓄力（0.7~0.9/s）才能放出高伤大扇区；满蓄伤害 400、扇区 60°、满升射程 11m；会被拿盾军团士兵正面格挡。",
            "免蓄力按住/点按直接瞬发，固定 1 秒攻击间隔（60 RPM）；无视军团士兵班长正面盾牌；伤害按 75% 蓄力结算（305），扇区与射程按 60% 蓄力结算（44°、未升 5.6m / 满升 7.4m）。",
            "无视班长盾牌 + 75% 蓄力伤害（305）+ 60% 蓄力范围（44° / 5.6~7.4m）。",
            "V1.19.6", "兼顾免蓄力手感与对抗盾兵/中近距离压制力。",
        ),
    ],
    "支援武器与背包（11项）": [
        (
            "S-01", "支援武器", "MG-94 机枪", "wep_mg_01",
            "弹容 150（MK2 250），换弹时间 5s，无穿甲（armorpiercing = false）。",
            "弹容 +50（150 → 200 / MK2 250 → 300），换弹时间缩短至 2.5s，新增小穿甲（armorpiercing = true，减 15 护甲）。",
            "弹容 +50 发 + 换弹时间减半（5s → 2.5s）+ 新增小穿甲（护甲 -15）。",
            "V1.20.6", "增强火力压制续航、缩短站桩换弹风险，并破除轻中甲减伤。",
        ),
        (
            "S-02", "支援武器", "LAS-98 激光大炮", "wep_lasercannon_01",
            "原版出伤速度，无附加燃烧效果。",
            "出伤速度 +25%（delta_time ×1.25）；不附带火焰附伤。",
            "出伤 +25%（移除燃烧附伤）。",
            "V1.19.3+", "纯激光持续输出定位，不再附加燃烧。",
        ),
        (
            "S-03", "支援武器", "FLAM-40「焚化炉」", "wep_flamethrower_01",
            "直喷 200→300，地面火区 32/0.5s，挂 heavy_burn=100 DPS×2s（1层）。",
            "保留直喷与地面火区；燃烧改为专属叠层（最多 2 层，0.25s 间隔）：100 → 200 DPS×5s（满层精确为毒 100 DPS 的 2 倍，持续 5 秒）。",
            "燃烧从 100 DPS×2s 升级为最高 2 层 200 DPS×5s（毒的 2 倍）。",
            "V1.19.3+", "确立专业喷火支援武器独一无二的灼烧上限（重步者火效果一致）。",
        ),
        (
            "S-04", "支援武器", "RL-112 无后座力步枪", "wep_rpg_01",
            "弹药背包 6 发，单人换弹 5s；命中首个单位（含大型单位）即停止。",
            "背包备弹 6 → 8 发，单人换弹 5s → 3.5s；新增「不可阻挡（unstoppable）」并绕过 large 单位阻挡，可穿透整条直线（含坦克/战车/重甲巨兽），仅被墙体/地形/护盾挡停。",
            "备弹 +2 + 换弹 -1.5s（5s→3.5s）+ 直线贯穿多个坦克/重甲。",
            "V1.19.3+", "与 EAT-17 无视护甲拉开定位差异，强化直线穿杀价值。",
        ),
        (
            "S-05", "支援武器", "EAT-17 抛弃式反战车火箭", "wep_law_01",
            "直击 2800/3200，斜角命中重甲会跳弹减伤。",
            "直击与爆炸全面赋予无视护甲（ignore_armor）。",
            "新增无视护甲，任意角度稳定打出全额反坦克伤害。",
            "V1.19.2", "配合精准呼叫可双槽连发应急反甲。",
        ),
        (
            "S-06", "支援武器", "AC-22「达姆」机炮", "wep_20mm_cannon",
            "打空换弹 4s / 未打空快换 3s。",
            "打空换弹缩短至 3s / 未打空快换缩短至 2s。",
            "换弹时间整体缩短 1 秒（4/3s → 3/2s）。",
            "V1.19.2", "改善中甲主力支援武器的作战流畅度。",
        ),
        (
            "S-07", "支援武器", "MLS-4X「突击队」", "wep_missile_launcher_01",
            "背包备弹 6 发，单人换弹 5s。",
            "背包备弹 6 → 8 发，单人换弹 5s → 3.5s。",
            "备弹 +2 + 单人换弹 -1.5s（5s→3.5s）。",
            "V1.19.3+", "提升单人携带突击队的持续反甲可用性。",
        ),
        (
            "S-08", "支援武器", "M-25「雷鸣」迫击炮", "wep_mortar_01",
            "未升级单弹匣 2 轮（6 枚）；升级扩容后单弹匣 4 轮（12 枚）。",
            "升级后单弹匣由 4 轮（12 枚）调整为 3 轮（9 枚）；未升级（2 轮 / 6 枚）保持不变。",
            "升级单弹匣 4 轮（12 枚）→ 3 轮（9 枚），未升级不变。",
            CURRENT_VER, "适度约束满级雷鸣单梭压制力，拉齐重火力支援武器竞争格局。",
        ),
        (
            "S-09", "背包无人机", "AD-334「护卫犬」", "equipment_drone_defensive_01",
            "伤害 50，最大跟速 10，开火转向慢，发现目标未瞄准就先开火且跑离 8m 强行断锁导致空射/不开火。",
            "伤害 50 → 150（×3）；最大跟速 10 → 16，扫描间隔 1s → 0.35s，开火转向加快；新增枪口 20° 夹角门控 + 0.2s 墙体遮挡复检（偏离或被挡立即停火省弹）+ 放宽奔跑断锁至 12.5m。",
            "伤害 3 倍 + 彻底修复奔跑/转向时对空气浪费弹药和跟丢不开火问题。",
            "V1.19.3", "极大改善高机动走位下的护卫犬实用度。",
        ),
        (
            "S-10", "背包无人机", "AD-289「天使」", "equipment_drone_heal_01",
            "治疗剂容量 50（升级后 100）。",
            "治疗剂容量提升至 200。",
            "单次出航续航大幅翻倍（50/100 → 200）。",
            "V1.19.2", "减少频繁回背包充能的空窗期。",
        ),
        (
            "S-11", "防御背包", "SH-32 定向动能护盾", "equipment_projected_shield_backpack_01",
            "正面 120° 护盾护甲区间：MK1 20~400 / MK2-3 30~600。",
            "正面护盾护甲区间 ×1.25：MK1 25~500 / MK2-3 37.5~750（对已出生角色即时生效）。",
            "正面跳弹与减伤阈值整体提升 25%。",
            "V1.19.6", "由 +50% 回调至 +25%，平衡正面对射强度。",
        ),
    ],
    "载具与机甲（5项）": [
        (
            "V-01", "机甲", "EXO-44「步行者」外骨骼装甲", "gameobject_mechsuit_01",
            "机枪 75/110 伤无穿甲（armorpiercing=false）；导弹受护甲/入射角影响；打空无法补弹。",
            "转管机枪增加手枪同款穿甲（armorpiercing=true）；导弹改为无视护甲；配合装填大师可独立补给机枪或 8 发导弹（每臂 1 格补给）。",
            "机枪获得中甲穿甲 + 导弹无视护甲 + 双臂可补给。",
            "V1.19.3", "全能型机甲，中甲清杂与导弹反重甲兼顾。",
        ),
        (
            "V-02", "装甲车", "M5 步兵战车（APC）", "gameobject_infantryvehicle_main_turret",
            "顶部主炮伤害较低，主要靠射速刮痧。",
            "保持原射速、散布、射程与手感不变，主炮伤害与穿甲改为 AC-22 达姆机炮数值（600 / 暴击 720，armorpiercing=false）。",
            "主炮单发伤害大幅提升至达姆机炮标准。",
            "V1.19.2", "提升 APC 炮手位输出价值。",
        ),
        (
            "V-03", "机甲", "EXO-48「黑曜石」", "gameobject_mechsuit_02",
            "双臂机炮各 250 发（总 500 发），单发伤害 180 → MK3 250。",
            "双臂机炮伤害与穿甲改为 AC-22 达姆机炮数值（600 / 暴击 720）；两臂弹药量削弱一半（250 → 125 发/臂，总计 250 发）；配合装填大师双臂可独立补弹（每臂 1 格补给）。",
            "单发伤害提升至 600/720（2.4~3.3x）+ 总弹药减半（500→250）+ 双臂独立补给。",
            "V1.19.3", "高爆发清中甲特化机甲，控弹更有策略性。",
        ),
        (
            "V-04", "机甲", "EXO-51「重步者」", "gameobject_mechsuit_03",
            "90mm 大炮 10/15 发；喷火器 200/300 燃料、直喷 250 伤、挂 100 DPS×2s 单层燃烧。",
            "大炮与喷火器弹容均 +50%（大炮 15/22 发、喷火 300/450）；喷火器直喷伤害 250 → 350，燃烧与焚化炉一致最多叠 2 层至 200 DPS×5s（毒的 2 倍）；配合装填大师大炮与喷火器均可独立补弹。",
            "双臂弹容 +50% + 喷火直喷 +40% & 2 层 200 DPS×5s 灼烧 + 双臂可补给。",
            "V1.19.3+", "重装推进核心，喷火清海与大炮反坦分工明确。",
        ),
        (
            "V-05", "轻型载具", "MC-109「神锤」摩托车", "gameobject_bike_01",
            "原版耐久偏脆，极易被流弹/冲撞炸毁。",
            "载具生命值翻倍（×2）。",
            "血量 +100%。",
            "V1.19.2", "提高快速机动载具容错率。",
        ),
    ],
    "炮台与进攻战备（7项）": [
        (
            "T-01", "防御炮台", "A/MG-11 转管机枪炮台", "gameobject_hellpod_minigun_turret",
            "原版耐久偏低，无穿甲（armorpiercing=false）。",
            "生命值 ×3；机枪赋予手枪同款穿甲（armorpiercing=true）。",
            "3 倍血量 + 中甲穿甲能力。",
            "V1.19.2", "提升防线存活性与对中甲压制力。",
        ),
        (
            "T-02", "防御炮台", "A/RX-34 轨道炮炮台", "gameobject_hellpod_railcannon_turret",
            "原版耐久偏低，且无法击穿重型装甲。",
            "生命值 ×3；当处于「阵地核心」30m 加成状态下时，额外获得反重甲能力（无视重甲减免），离开加成范围后自动还原。",
            "3 倍血量 + 阵地核心加成时可反重甲。",
            "V1.19.7", "强化阵地核心与轨道炮炮台的组合防重甲能力。",
        ),
        (
            "T-03", "防御炮台", "A/GL-8 发射器炮台", "gameobject_hellpod_grenade_turret",
            "原版耐久偏低。",
            "生命值 ×3。",
            "3 倍血量。",
            "V1.19.2", "与另外两座自动炮台耐久统一。",
        ),
        (
            "T-04", "防御炮台", "A/AC-6 特斯拉塔", "gameobject_hellpod_tesla_01",
            "电击范围 8m，索敌数量较少。",
            "电击射程 ×1.25（8m → 10m，并配套 1.25x 蓝圈范围粒子特效），同时索敌目标增至 5 个。",
            "范围扩大 25%（配精准蓝圈）+ 同时电击 5 目标。",
            "V1.19.2", "区域封锁能力显著增强。",
        ),
        (
            "T-05", "进攻战备", "「辩护者」空投炸弹", "stratagem_dive_bomb",
            "冷却 10s，有限次数（10 → 15 次）。",
            "冷却调整为 15s，移除次数上限（无限使用）。",
            "有限 15 次 → 无限次数（CD 10s → 15s）。",
            "V1.19.2", "从消耗品转为常规高频近距炸弹。",
        ),
        (
            "T-06", "进攻战备", "外层空间轨道激光炮攻击", "stratagem_orbital_strike",
            "原版内外伤害偏低且受护甲影响；索敌半径仅 15m；无法锁定坦克、重甲巨兽及任务建筑。",
            "爆心与外围伤害均 ×5 且无视护甲；索敌追踪范围 ×2（15m → 30m，敌军与任务建筑同步）；清空 untargetable_units 限制，可锁定生化战车、虫族重甲巨兽，以及虫族重巢/生化防空炮/光能信标（与敌军按距离混排索敌）。",
            "5 倍无视护甲伤害 + 索敌范围 ×2（15m→30m）+ 解锁全目标锁定（含任务建筑与重甲载具）。",
            "V1.20.7", "扩大激光自动寻敌与转火覆盖面，确立强力反重甲/拆目标杀手锏定位，又不至于过度融化 Boss 血量。",
        ),
        (
            "T-07", "进攻战备", "「大锤」精准火炮", "stratagem_precision_artillery",
            "冷却 120s，外围爆炸伤害 650。",
            "冷却缩短至 90s，外围爆炸伤害提升至 2000。",
            "冷却 -30s + 外围伤害 650 → 2000（+208%）。",
            "V1.19.2", "解决精准火炮边缘炸不死目标的尴尬。",
        ),
    ],
    "敌军增强（4项）": [
        (
            "E-01", "生化人", "军团士兵（带盾）手雷强化", "cyborg_soldier_shield",
            "投掷力气 power=1.0，最大投掷距离 10m，抛射仰角 0.873 rad。",
            "投掷力气 +50%（1.0 → 1.5），同步拉大最大投掷射程至 15m 并压平抛射仰角至 0.58 rad（保证手雷飞得更远更快且精准落在潜兵脚下，不会全砸到身后）。",
            "投掷力度 +50% + 射程 10→15m + 低平弹道精准落点。",
            "V1.19.3", "避免只加力度导致手雷全部越过潜兵头顶的物理缺陷。",
        ),
        (
            "E-02", "光能者", "光能全单位生命值强化", "characters/illuminate_*",
            "原版各光能单位本体生命值。",
            "全部 13 种光能者单位（含观测者、步行者、光猎者、幻光大师、决策者、方尖碑、巨眼等）本体生命值 +25%（×1.25），护盾值保持原版。",
            "全光能阵营本体血量 +25%。",
            "V1.19.3", "增强破盾后的承伤能力，防止被加强后的武器瞬间融化。",
        ),
        (
            "E-03", "全三族·N12～N15", "三族 N12～N15 威胁分预算制整队协同巡逻", "PatrolManager / EnemyGroupSettings",
            "原版高难巡逻队兵种单一、体量畸形（光能单只观测者 vs 生化 6 猎犬），外环分散刷出且各兵种移速不一（巨型者原地罚站）。",
            "N12～N15 普通关卡（含自由选图）整队替换为「随机人数 + 威胁分预算窗口 + 必带 1~2 警报员 + 概率头目/重型 + 实战随从池」：N12=3~5只(7~12分)、N13=4~6只(9~15分)、N14=4~6只(10~18分)、N15=5~7只(13~21分)；中型头目(25%~50%)与重型(N14 15% / N15 25%)带排队+在场同屏安全帽（单人限 1 / 多人限 2，三族同屏全局共享）；生化步兵战车巡逻保持 max_spawned=1 配 0~2/1~2 名中坚护卫；全队内环紧刷（含重甲 1.15m）、同步起步弹性队列同行（修复巨型者罚站）、遇敌/警报全队相互掩护，上限抬至 30/33/36/40 且警报期主动让路。",
            "全三族 N12+ 威胁分预算随机整队替换（防太水也防扎堆）+ 同刷同行相互掩护 + 防卡重甲，保留原版移速。",
            "V1.20.10", "兼顾随机惊喜、单人合理压力与防多盾哥/多坦克扎堆，关开关自动还原。",
        ),
        (
            "E-04", "全三族·N12～N15", "N12～N15 正常关卡警报与报复打击波次重做", "EncounterSettings / ObjectiveGenocideComponent",
            "原版 N12 光能警报与生化报复与 N11 完全相同；N13～N15 砍掉大量常规火力/突击兵种，靠 4 首领/10 屠夫/10 指挥官/4 巨兽/5 决策者/3 方尖碑等纯堆怪制造难度。",
            "严格保留 N1～N11 原版波次；为 N12～N15 的正常关卡警报与报复打击按三族各重做 4 档 × 7 波（覆盖易/中/难 cost 桶）立体协同波次：重甲核按 N12(1~2) → N13(2) → N14(2~3) → N15(3) 梯次递增，同时全族常规轻中甲火力、突击与控场兵种全面回归协同配伍（报复关带 wave_start / wave_amount_limit 保护），兼容三族混编且在用户开启自定义出怪「只用」规则时自动让路。",
            "保留 N1～N11 原版、拉开 N12 差距、告别单一重甲/肉海刷屏，改为梯次立体多兵种协同。",
            "V1.20.10", "让无战备平衡下的常规配装也具备清晰分工与高难可打性，关开关 100% 还原。",
        ),
    ],
}


# ---------------------------------------------------------------------------
# 样式定义
# ---------------------------------------------------------------------------
FONT_FAMILY = "Microsoft YaHei"

THIN_SIDE = Side(style="thin", color="D0D7DE")
MED_NAVY = Side(style="medium", color="1F3864")
BORDER_CELL = Border(left=THIN_SIDE, right=THIN_SIDE, top=THIN_SIDE, bottom=THIN_SIDE)
BORDER_HEADER = Border(left=THIN_SIDE, right=THIN_SIDE, top=MED_NAVY, bottom=MED_NAVY)

FILL_TITLE = PatternFill("solid", fgColor="162A4C")
FILL_SUBTITLE = PatternFill("solid", fgColor="E9EFF8")
FILL_HEADER = PatternFill("solid", fgColor="1F3864")
FILL_ZEBRA = PatternFill("solid", fgColor="F6F8FB")
FILL_WHITE = PatternFill("solid", fgColor="FFFFFF")
FILL_NEW = PatternFill("solid", fgColor="FFF7E6")  # 当前版本新改/更新项浅琥珀高亮
FILL_VER_NEW = PatternFill("solid", fgColor="FCE3B4")
FILL_VER_OLD = PatternFill("solid", fgColor="E8EEF5")

FONT_TITLE = Font(name=FONT_FAMILY, size=15, bold=True, color="FFFFFF")
FONT_SUB = Font(name=FONT_FAMILY, size=10, italic=False, color="1F3864")
FONT_HEADER = Font(name=FONT_FAMILY, size=10, bold=True, color="FFFFFF")
FONT_CELL = Font(name=FONT_FAMILY, size=10, color="1F2328")
FONT_BOLD = Font(name=FONT_FAMILY, size=10, bold=True, color="1F2328")
FONT_CODE = Font(name="Consolas", size=9, color="4B5563")
FONT_DIFF = Font(name=FONT_FAMILY, size=10, bold=True, color="0B5394")
FONT_VER_NEW = Font(name=FONT_FAMILY, size=9, bold=True, color="9A4D00")
FONT_VER_OLD = Font(name=FONT_FAMILY, size=9, color="4B5563")


def estimate_row_height(row_vals, widths) -> float:
    max_lines = 1
    for val, w in zip(row_vals, widths):
        text = str(val or "")
        if not text:
            continue
        lines = 0
        # 粗略按中文宽 2、ASCII 宽 1 估算换行
        eff_w = max(8, w - 3)
        for seg in text.split("\n"):
            units = sum(2 if ord(ch) > 127 else 1 for ch in seg)
            lines += max(1, (units + eff_w - 1) // eff_w)
        if lines > max_lines:
            max_lines = lines
    return max(24.0, min(145.0, max_lines * 16.5 + 8.0))


def build_overview_sheet(wb: Workbook):
    ws = wb.active
    ws.title = "总览与更新日志"
    ws.views.sheetView[0].showGridLines = True

    ws.merge_cells("A1:E1")
    ws["A1"] = f"绝地潜兵 1「更好的战略配备」全量改动与原版对比表（{CURRENT_VER}）"
    ws["A1"].font = FONT_TITLE
    ws["A1"].fill = FILL_TITLE
    ws["A1"].alignment = Alignment(horizontal="left", vertical="center", indent=1)
    ws.row_dimensions[1].height = 34

    ws.merge_cells("A2:E2")
    ws["A2"] = (
        f"当前版本：{CURRENT_VER}   |   生成日期：{BUILD_DATE}   |   "
        "维护脚本：tools/gen_better_loadout_excel.py（每次平衡更新同步重新生成）   |   浅橙色行 = 当前最新版本更新项"
    )
    ws["A2"].font = FONT_SUB
    ws["A2"].fill = FILL_SUBTITLE
    ws["A2"].alignment = Alignment(horizontal="left", vertical="center", indent=1)
    ws.row_dimensions[2].height = 24

    # 分页统计表
    ws["A4"] = "分页模块统计"
    ws["A4"].font = Font(name=FONT_FAMILY, size=11, bold=True, color="1F3864")
    ws.row_dimensions[4].height = 24

    stat_headers = ["分页名称", "总改动项数", f"{CURRENT_VER} 新增/调整", "覆盖范围说明", "源码位置"]
    src_map = {
        "系统与通用机制": ("副武器/手雷分离、3颗手雷、3s真隐身烟雾、分级燃烧、冲锋枪快拔", "better_loadout_menu.lua / better_gear.lua"),
        "天赋改动（10项）": ("4 项原版天赋增强 + 6 项全新天赋（装填大师/驾驶证/静默协议/阵地核心/拾荒者/轨道火力权限）", "better_perks.lua / better_loadout_menu.lua"),
        "主武器改动（14项）": ("解放者/制裁者/双重自由/破裂者/三冲锋枪/建构/长柄镰/电弧/野营者/抑制者/焦土/电弧霰弹", "better_gear.lua"),
        "支援武器与背包（11项）": ("MG94/激光大炮/焚化炉/无后座/EAT/达姆/突击队/雷鸣/护卫犬/天使/动能盾", "better_gear.lua"),
        "载具与机甲（5项）": ("EXO-44 步行者、M5 APC、EXO-48 黑曜石、EXO-51 重步者、神锤摩托", "better_gear.lua / better_perks.lua"),
        "炮台与进攻战备（7项）": ("三座炮台、特斯拉塔、辩护者、轨道激光炮、大锤精准火炮", "better_gear.lua"),
        "敌军增强（4项）": ("带盾军团精准扔雷、光能血量+25%、三族N12+全池随机协同巡逻(N15含重甲)、N12～N15警报与报复波次重做", "better_gear.lua"),
    }

    for c, h in enumerate(stat_headers, 1):
        cell = ws.cell(5, c, h)
        cell.font = FONT_HEADER
        cell.fill = FILL_HEADER
        cell.alignment = Alignment(horizontal="center", vertical="center")
        cell.border = BORDER_HEADER
    ws.row_dimensions[5].height = 24

    r = 6
    total_all = 0
    total_new = 0
    for sname, rows in SHEETS_DATA.items():
        cnt = len(rows)
        cnt_new = sum(1 for row in rows if row[7] == CURRENT_VER)
        total_all += cnt
        total_new += cnt_new
        desc, src = src_map.get(sname, ("", ""))
        vals = [sname, cnt, cnt_new, desc, src]
        fill = FILL_ZEBRA if r % 2 == 1 else FILL_WHITE
        for c, v in enumerate(vals, 1):
            cell = ws.cell(r, c, v)
            cell.fill = fill
            cell.border = BORDER_CELL
            cell.font = FONT_BOLD if c == 1 else (FONT_CODE if c == 5 else FONT_CELL)
            cell.alignment = Alignment(
                horizontal="center" if c in (2, 3) else "left",
                vertical="center",
                wrap_text=True,
            )
            if c == 3 and cnt_new > 0:
                cell.font = FONT_VER_NEW
                cell.fill = FILL_VER_NEW
        ws.row_dimensions[r].height = 22
        r += 1

    # 合计行
    for c, v in enumerate(["合计", total_all, total_new, "全部改动均受「更好的战略配备」开关门控，关闭或进试炼场自动还原原版", "mod/src/better_*.lua"], 1):
        cell = ws.cell(r, c, v)
        cell.fill = FILL_SUBTITLE
        cell.border = BORDER_HEADER
        cell.font = FONT_BOLD
        cell.alignment = Alignment(horizontal="center" if c in (2, 3) else "left", vertical="center")
    ws.row_dimensions[r].height = 24

    # 版本更新日志
    r += 2
    ws.cell(r, 1, "版本更新日志").font = Font(name=FONT_FAMILY, size=11, bold=True, color="1F3864")
    ws.row_dimensions[r].height = 24
    r += 1

    log_headers = ["版本", "更新日期", "主题", "详细变更内容"]
    ws.merge_cells(start_row=r, start_column=4, end_row=r, end_column=5)
    for c, h in enumerate(log_headers, 1):
        cell = ws.cell(r, c, h)
        cell.font = FONT_HEADER
        cell.fill = FILL_HEADER
        cell.alignment = Alignment(horizontal="center", vertical="center")
        cell.border = BORDER_HEADER
    ws.cell(r, 5).border = BORDER_HEADER
    ws.cell(r, 5).fill = FILL_HEADER
    ws.row_dimensions[r].height = 24
    r += 1

    for ver, dt, title, detail in CHANGELOG:
        ws.merge_cells(start_row=r, start_column=4, end_row=r, end_column=5)
        is_cur = (ver == CURRENT_VER)
        fill = FILL_NEW if is_cur else FILL_WHITE
        for c, v in enumerate([ver, dt, title, detail], 1):
            cell = ws.cell(r, c, v)
            cell.fill = FILL_VER_NEW if (c == 1 and is_cur) else fill
            cell.border = BORDER_CELL
            cell.font = FONT_VER_NEW if (c == 1 and is_cur) else (FONT_BOLD if c in (1, 3) else FONT_CELL)
            cell.alignment = Alignment(
                horizontal="center" if c in (1, 2) else "left",
                vertical="center",
                wrap_text=True,
            )
        ws.cell(r, 5).border = BORDER_CELL
        ws.cell(r, 5).fill = fill
        ws.row_dimensions[r].height = estimate_row_height([ver, dt, title, detail], [12, 14, 24, 90])
        r += 1

    for c, w in enumerate([24, 14, 24, 54, 40], 1):
        ws.column_dimensions[get_column_letter(c)].width = w


def build_detail_sheet(wb: Workbook, title: str, rows: list):
    ws = wb.create_sheet(title=title)
    ws.views.sheetView[0].showGridLines = True

    last_col = get_column_letter(len(HEADERS))
    ws.merge_cells(f"A1:{last_col}1")
    ws["A1"] = f"「更好的战略配备」{title} — 原版对照表（{CURRENT_VER} | {BUILD_DATE}）"
    ws["A1"].font = FONT_TITLE
    ws["A1"].fill = FILL_TITLE
    ws["A1"].alignment = Alignment(horizontal="left", vertical="center", indent=1)
    ws.row_dimensions[1].height = 30

    for c, h in enumerate(HEADERS, 1):
        cell = ws.cell(2, c, h)
        cell.font = FONT_HEADER
        cell.fill = FILL_HEADER
        cell.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
        cell.border = BORDER_HEADER
    ws.row_dimensions[2].height = 26

    for idx, row in enumerate(rows, start=3):
        is_new = (row[7] == CURRENT_VER)
        row_fill = FILL_NEW if is_new else (FILL_ZEBRA if idx % 2 == 1 else FILL_WHITE)

        for c, val in enumerate(row, 1):
            cell = ws.cell(idx, c, val)
            cell.border = BORDER_CELL
            cell.fill = row_fill
            if c == 1:
                cell.font = FONT_BOLD
                cell.alignment = Alignment(horizontal="center", vertical="center")
            elif c == 2:
                cell.font = FONT_CELL
                cell.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
            elif c == 3:
                cell.font = FONT_BOLD
                cell.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)
            elif c == 4:
                cell.font = FONT_CODE
                cell.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)
            elif c == 7:
                cell.font = FONT_DIFF
                cell.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)
            elif c == 8:
                cell.font = FONT_VER_NEW if is_new else FONT_VER_OLD
                cell.fill = FILL_VER_NEW if is_new else FILL_VER_OLD
                cell.alignment = Alignment(horizontal="center", vertical="center")
            else:
                cell.font = FONT_CELL
                cell.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True)

        ws.row_dimensions[idx].height = estimate_row_height(row, COL_WIDTHS)

    for c, w in enumerate(COL_WIDTHS, 1):
        ws.column_dimensions[get_column_letter(c)].width = w

    ws.freeze_panes = "A3"
    ws.auto_filter.ref = f"A2:{last_col}{len(rows) + 2}"


def generate(out_paths: list[str]):
    wb = Workbook()
    build_overview_sheet(wb)
    for title, rows in SHEETS_DATA.items():
        build_detail_sheet(wb, title, rows)

    for path in out_paths:
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        wb.save(path)
        print(f"已生成 Excel 对比表：{path}（{CURRENT_VER}，共 {sum(len(v) for v in SHEETS_DATA.values())} 项）")

    try:
        import sync_official_balance  # noqa: E402
        sync_official_balance.sync_all(push_phone=False)
    except Exception as exc:  # noqa: BLE001
        print(f"[WARN] 同步 official_balance.json 失败：{exc}")


def main():
    parser = argparse.ArgumentParser(description="生成「更好的战略配备」改动对比 Excel 表")
    parser.add_argument("--out", action="append", help="输出路径（可多次指定）")
    args = parser.parse_args()
    targets = args.out or [DEFAULT_OUT]
    generate(targets)


if __name__ == "__main__":
    main()
