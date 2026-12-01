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
            "烟雾内触发真·隐身（完全屏蔽敌军索敌与拉警报），将手持烟雾手雷生成的烟雾持续时间压缩至 3 秒，到期同步销毁烟雾粒子特效与隐藏区域模型；保留 3 颗。",
            "真隐身 + 持续 12s → 3s 且到期同步消失烟雾视觉模型；不影响轰鸣者烟雾炮击的 12s。",
            "V1.19.3+", "保留战术过点/扶人/拆终端能力，避免无限隐身与烟雾视觉残留。",
        ),
        (
            "SYS-04", "状态机制", "分级燃烧系统（毒气基准）", "StatusSettings.burn",
            "small_burn=12×2s、regular_burn=24×5s、heavy_burn=100×2s；原版按剩余时间覆写，存在“弱火吞强火”Bug；剧毒 heavy_poison_damage=100 DPS×5s。",
            "以毒气 100 DPS×5s 为基准：\n• 我方常规火（除焚化炉/重步者外）：1 层，100 DPS×5s（毒的 1 倍，持续 5 秒）；\n• 焚化炉 & 重步者喷火器：最多叠 2 层（0.25s 冷却），100→200 DPS×5s（满层毒的 2 倍，重步者与焚化炉一致）；\n• 敌军火焰：完全保持原版数值与原版逻辑（24/100 DPS）。",
            "我方常规火 = 1× 毒（1层×5s）、焚化炉/重步者 = 最高 2 层（2× 毒×5s），按最高伤保留；敌军火不再秒人。",
            "V1.19.3+", "同时修复了原版弱火覆盖强火与 add_status 命令名问题。",
        ),
        (
            "SYS-05", "武器手感", "冲锋枪单手快拔 & 极速切枪", "wep_submachinegun_*",
            "手持冲锋枪时切副武器需正常切枪时间；开火状态不可直接按近战打断挥刀。",
            "冲锋枪与任意副武器互切压缩至 0.04s；副武器装备军刀时，手持冲锋枪（含开火态）按近战键无 CD 瞬切军刀挥砍，结束后自动无 CD 切回冲锋枪。",
            "冲锋枪获得独有的单手副武器极速联动手感。",
            "V1.19.2", "对 SMG-45 防卫者、MP-98 骑士、SMG-34 忍者全部生效。",
        ),
    ],
    "天赋改动（7项）": [
        (
            "P-01", "原版增强", "激光瞄准模块", "perk_lasersight",
            "提供一条可见红色激光瞄准线，无其他伤害或射程加成。",
            "保留激光线；激光瞄准的敌军会被我方绿色炮台优先集火；仅对直射武器（firearm/beamweapon）生效：支援战备武器暴击伤害 +75%，主/副武器暴击伤害 +25%，射程 +50%。",
            "新增炮台标靶联动 + 直射武器大幅暴击与射程加成（抛物线/喷射/电弧武器不吃加成）。",
            "V1.19.2", "强化精准直射流与炮台协同定位。",
        ),
        (
            "P-02", "原版增强", "重型护甲", "perk_heavy_armor",
            "增加重甲护甲值，但附带显著冲刺移动速度惩罚，仍会被击倒。",
            "保留重甲护甲；移除冲刺移速惩罚；完全免疫击倒效果；最终受到的所有伤害减免 50%。",
            "无减速 + 免击倒 + 全局减伤 50%，生存力质变。",
            "V1.19.2", "适合正面抗线与近战/重火力推进。",
        ),
        (
            "P-03", "原版增强", "有力的臂膀", "perk_strong_arm",
            "手雷/战备投掷更远；近战伤害 +50；原版单次近战仅命中 1 个目标。",
            "保留远投；近战伤害在原版基础上再额外 +50（总 extra_melee_power=100）；近战受击判定增至最多同时命中 2 个目标。",
            "近战额外 +50 伤 + 双目标横扫判定。",
            "V1.19.2", "配合副武器军刀或刺刀清杂极具手感。",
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
            "原版无此天赋；载具与机甲弹药打空无法补给。",
            "出生主/副武器及自己呼叫落地的支援武器/弹药包直接满备弹；背负补给包时按 R 可为所有机甲双臂武器（EXO-44机枪/导弹、EXO-48左右机炮、EXO-51大炮/喷火器）及载具机枪/机炮/HAV主炮补弹。机甲两臂独立计费，优先补剩余比例最少的一臂，每臂消耗 1 格补给（机甲 8s / 载具 10s），HUD 采用与普通武器换弹相同的枪械图标颜色填充。",
            "全新续航天赋：落地满备弹 + 全机甲双臂独立按最少比例补给 + 原生图标填充进度。",
            "V1.19.3", "取代了旧版底部文字进度条，视觉与 M25 换弹一致。",
        ),
        (
            "P-06", "新增天赋", "机动车驾驶证", "perk_driver_license",
            "原版无此天赋；载具/机甲按原版基础机动性行驶。",
            "坐于载具/机甲驾驶位时：启动加速度与刹车/侧滑减速度 +100%（×2），移动速度 +50%（×1.5）；下车自动还原。",
            "全新载具机动天赋，大幅提升启停响应与转移速度。",
            "V1.19.2", "仅驾驶位生效，不污染其他载具。",
        ),
        (
            "P-07", "新增天赋", "我很神秘", "perk_mysterious",
            "原版无此天赋。",
            "脱离战斗/互动且 5 米内无存活敌军持续 8 秒后，进入类烟雾弹真·隐身；静止、步行、奔跑冲刺、爬行、飞扑、跳包、看地图、切枪、瞄准等均维持隐身（不限移速）；仅当执行互动/战斗动作（开火/近战/换弹/投雷/输战备/任务互动/搬箱/乘载具）、受伤害或 5 米内有敌军时立即破隐并重置 8 秒。HUD 战备冷却栏旁显示同款 32×32 小图标与 8 秒倒计时遮罩。",
            "全新潜行天赋：8s 脱战隐身（奔跑/飞扑/瞄准不破隐）+ 仅互动/开火/受伤/5m贴脸破隐 + HUD 战备同款 CD 图标。",
            "V1.19.3+", "房主端同时兼容本机与联机客机潜兵。",
        ),
    ],
    "主武器改动（12项）": [
        (
            "W-01", "突击步枪", "AR-19「解放者」", "wep_assaultrifle_01",
            "伤害 75 / 暴击 100。",
            "基础伤害 100 / 暴击伤害 120。",
            "伤害 +33%，暴击 +20%。",
            "V1.19.2", "拉升基础步枪实战击杀效率。",
        ),
        (
            "W-02", "霰弹枪", "SG-8「制裁者」", "wep_shotgun_02",
            "每次射击 10 颗弹丸。",
            "每次射击 16 颗弹丸。",
            "单发弹丸数量 +60%（10 → 16）。",
            "V1.19.2", "强化近距离爆发与覆盖密度。",
        ),
        (
            "W-03", "冲锋枪", "SMG-45「防卫者」", "wep_submachinegun_01",
            "伤害 60/70，射速 500，射程 13m，常规换弹，无单手快拔。",
            "伤害 80/90，射速 550，射程 18m，快换弹 1.2s/0.7s，换弹移速 1.5x；支持单手快拔军刀与 0.04s 极速切副武器。",
            "全面强化伤害、射速、射程与机动快换弹。",
            "V1.19.2", "单手高机动游走定位。",
        ),
        (
            "W-04", "冲锋枪", "MP-98「骑士」", "wep_submachinegun_02",
            "伤害 60/70，备弹 6/12，射程 13m，常规换弹。",
            "伤害 70/85，备弹 8/16，射程 18m，快换弹 1.2s/0.7s，换弹移速 1.5x；支持单手快拔与极速切枪。",
            "增伤 + 备弹扩大 + 射程 18m + 高机动快换弹。",
            "V1.19.2", "强化泼水压制与持续续航。",
        ),
        (
            "W-05", "冲锋枪", "SMG-34「忍者」", "wep_submachinegun_03",
            "伤害 70/80，射程 13m，仅穿甲无穿透；原版虽名消音但打中敌人仍立刻全组转头拉仇恨。",
            "伤害 80/95，射程 20m，快换弹 1.2s/0.7s，换弹移速 1.5x；穿甲升级保留穿甲并额外获得穿透（unstoppable）；新增真正消音偷袭机制：击中未警报巡逻队时不触发同组队友仇恨，受击单体 1.2s 内且血量 >50% 不立刻转身举盾（被看到仍正常警报）；支持单手快拔。",
            "穿甲+穿透双效 + 真正消音偷袭不惊动同组 + 20m 射程。",
            "V1.19.3", "定位为绕后清巡逻队（尤其带盾军团士兵群）专精武器。",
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
            "持续光束，满级伤害 275 / 暴击 550 DPS（低于镰刀满级 550 / 1558 DPS），热量只带来过热惩罚。",
            "基础出伤速度 +50%，并新增「随热量增伤」机制：热量从 0% 升至 100% 时伤害线性再乘 1.0x → 2.0x（总计 1.5x → 3.0x，满热临界 DPS 达 825 / 暴击 1650）。",
            "基础 +50% 出伤 + 满热最高 3 倍增伤，高热区间 DPS 正式超越镰刀。",
            "V1.19.3", "鼓励控温维持高热输出，确立持续光束核心优势。",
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
            "伤害 325 / 暴击 450。",
            "基础伤害 +100（325 → 425），暴击伤害 +200（450 → 650）。",
            "基础伤害 +31%，暴击伤害 +44%。",
            "V1.19.2", "强化高威半自动点杀定位。",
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
            "需长按蓄力（0.7~0.9/s）才能放出高伤大扇区；满蓄伤害 400、扇区 60°、满升射程 11m。",
            "免蓄力按住/点按直接瞬发，固定 1 秒攻击间隔（60 RPM），所有参数严格按 50% 蓄力结算：伤害 210、扇区 40°、未升射程 5m / 满升 6.5m。",
            "免蓄力 1s 瞬发 + 精确按 50% 蓄力平衡伤害与距离。",
            "V1.19.3+", "保留顺手免蓄力体验，将 25% 回调至 50% 蓄力与伤害。",
        ),
    ],
    "支援武器与背包（11项）": [
        (
            "S-01", "支援武器", "MG-94 机枪", "wep_mg_01",
            "弹容 150（MK2 250），换弹时间 5s。",
            "弹容 +50（150 → 200 / MK2 250 → 300），换弹时间缩短至 2.5s。",
            "弹容 +50 发 + 换弹时间减半（5s → 2.5s）。",
            "V1.19.2", "增强火力压制续航并缩短站桩换弹风险。",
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
            "1 级单弹匣 2 轮（6 枚，每次齐射 3 枚）；满级扩容后单弹匣 4 轮（12 枚）。",
            "满级扩容后的单弹匣容量从 4 轮（12 枚）削弱为 3 轮（9 枚），未升级 1 级仍保持 2 轮（6 枚）。",
            "满级单弹匣 4 发 → 3 发（12 枚 → 9 枚，-25%）。",
            "V1.19.3", "平衡雷鸣单弹匣连续清场与爆发压制力。",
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
            "正面护盾护甲区间 ×1.5：MK1 30~600 / MK2-3 45~900（对已出生角色即时生效）。",
            "正面跳弹与减伤阈值整体提升 50%。",
            "V1.19.2", "增强正面对射与抗小中口径能力。",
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
            "原版耐久偏低。",
            "生命值 ×3。",
            "3 倍血量。",
            "V1.19.2", "减少被敌军瞬间拍碎的情况。",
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
            "原版内外伤害偏低且受护甲影响；无法锁定坦克、重甲巨兽及任务建筑。",
            "爆心与外围伤害均 ×10 且无视护甲；清空 untargetable_units 限制，可锁定生化战车、虫族重甲巨兽，以及虫族重巢/生化防空炮/光能信标（与敌军按距离混排索敌）。",
            "10 倍无视护甲伤害 + 解锁全目标锁定（含任务建筑与重甲载具）。",
            "V1.19.2", "回归超级杀手锏定位，180s 长冷却物有所值。",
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
            "E-01", "全阵营·多人", "全敌军移动速度强化", "ALL_ENEMY_PATHS",
            "单人与多人对局敌军移速相同。",
            "开启「更好的战略配备」且对局活跃玩家数 ≥ 2（多人模式）时，全部 37 种敌军的移动速度、巡逻速度、倒地/受伤移速统一 +25%（×1.25）；单人或关闭模式自动无损还原。",
            "多人联机全敌军移速 +25%，单人不触发。",
            "V1.19.3", "对冲多人火力膨胀，维持高难压迫感。",
        ),
        (
            "E-02", "生化人", "军团士兵（带盾）手雷强化", "cyborg_soldier_shield",
            "投掷力气 power=1.0，最大投掷距离 10m，抛射仰角 0.873 rad。",
            "投掷力气 +50%（1.0 → 1.5），同步拉大最大投掷射程至 15m 并压平抛射仰角至 0.58 rad（保证手雷飞得更远更快且精准落在潜兵脚下，不会全砸到身后）。",
            "投掷力度 +50% + 射程 10→15m + 低平弹道精准落点。",
            "V1.19.3", "避免只加力度导致手雷全部越过潜兵头顶的物理缺陷。",
        ),
        (
            "E-03", "虫族（东线）", "N12+ 巡逻队指挥官编组", "PatrolManager / EnemyGroupSettings",
            "原版虫族全难度巡逻队仅含侦察虫/追踪虫/先驱虫/黑暗影者，不含虫族指挥官；同时在场巡逻单位上限 9 只。",
            "N12 及以上难度虫族任务中，所有巡逻队编组在原版巡逻兵基础上额外附带 1 只虫族指挥官（bug_warrior_commander）+ 3 只精英战士（bug_warrior_elite）；同步将虫族巡逻同时在场上限从 9 提高至 22，防止单队人数增加后卡死巡逻刷新。",
            "东线 N12+ 巡逻队新增 1 指挥官 + 3 精英，巡逻上限 9 → 22。",
            "V1.19.3", "关闭模式或开新局自动还原原版 EnemyGroupSettings。",
        ),
        (
            "E-04", "光能者", "光能全单位生命值强化", "characters/illuminate_*",
            "原版各光能单位本体生命值。",
            "全部 13 种光能者单位（含观测者、步行者、光猎者、幻光大师、决策者、方尖碑、巨眼等）本体生命值 +25%（×1.25），护盾值保持原版。",
            "全光能阵营本体血量 +25%。",
            "V1.19.3", "增强破盾后的承伤能力，防止被加强后的武器瞬间融化。",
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
        "系统与通用机制": ("副武器/手雷分离、3颗手雷、2.5s真隐身烟雾、分级燃烧、冲锋枪快拔", "better_loadout_menu.lua / better_gear.lua"),
        "天赋改动（7项）": ("4 项原版天赋增强 + 3 项全新天赋（装填大师/驾驶证/我很神秘）", "better_perks.lua / better_loadout_menu.lua"),
        "主武器改动（12项）": ("解放者/制裁者/三冲锋枪/建构/长柄镰/电弧/野营者/抑制者/焦土/电弧霰弹", "better_gear.lua"),
        "支援武器与背包（10项）": ("MG94/激光大炮/焚化炉/无后座/EAT/达姆/突击队/护卫犬/天使/动能盾", "better_gear.lua"),
        "载具与机甲（5项）": ("EXO-44 步行者、M5 APC、EXO-48 黑曜石、EXO-51 重步者、神锤摩托", "better_gear.lua / better_perks.lua"),
        "炮台与进攻战备（7项）": ("三座炮台、特斯拉塔、辩护者、轨道激光炮、大锤精准火炮", "better_gear.lua"),
        "敌军增强（4项）": ("多人全敌移速+25%、军团士兵扔雷强化、虫族N12+指挥官巡逻、光能血量+25%", "better_gear.lua"),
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


def main():
    parser = argparse.ArgumentParser(description="生成「更好的战略配备」改动对比 Excel 表")
    parser.add_argument("--out", action="append", help="输出路径（可多次指定）")
    args = parser.parse_args()
    targets = args.out or [DEFAULT_OUT]
    generate(targets)


if __name__ == "__main__":
    main()
