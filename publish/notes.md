Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.3）/ What's Changed (vs V1.20.3)

- **战绩页升级：他人分享标识、多选批量删除与已上传标记 / Results Page Upgrades**
  - **区分他人分享与自己的战绩**：导入的他人战绩/回放在列表中以浅蓝底色、左侧色条及「分享」徽章清晰标出，战绩详情卡片标题旁显示「他人分享」标签，列表统计栏同步显示他人分享局数。
  - **多选批量删除（含回放确认）**：顶栏新增「批量删除」按钮，支持与「上传回放」一致的原地多选（全选 / 全选他人分享 / 清空）；确认删除时明确提示选中战绩条数及附带回放录像条数与大小，可一键连同回放录像一起删除（或仅删战绩保留录像）。
  - **已上传标识与防重传**：已上传回放在列表与详情卡片中均带有「已上传」底色与标签，并自动禁止重复上传。
- **灵魂互换联机与天赋 Bug 修复 / Soul-Swap Co-op & Perk Bug Fixes**
  - **修复灵魂互换客机不调换位置**：修复新版本灵魂互换仅房主瞬移、客机队友不动的问题——开局重置互换序号避免重开/跨局序号落后被丢弃，改用即时物理射线（`immediate_raycast`）并补齐 `1.85m` 地面高度兜底，开局发送哨兵广播隔离旧大厅残留消息，规范化 LAN PeerID 匹配并启用无条件 `0.1s` 客机轮询。
  - **修复静默协议多手柄槽位检测 Bug**：修复多手柄本地玩家检测中的未定义变量，避免多槽位环境下触发异常。
- **「更好的战备平衡」全面调优与「更自由的战备选择」原版军刀 / Official Balance Tuning & Vanilla Saber**
  - **更自由的战备选择**：副武器栏现可直接选择**原版军刀**；仅在同时开启「更好的战备平衡」时升级为平衡版军刀属性。
  - **武器与战备调优**：`LHO-63 野营者` 调整为 `325` 基础伤害 / `900` 暴击伤害；`SG-8 制裁者` 回调为原版 `10` 颗 × `80` 伤害（`800` 裸伤）并新增小穿甲（`armorpiercing`）；`SG-8S 双重自由` 保留原版 `30°` 散布、伤害与换弹移速，换弹时间缩短至 `1.3s`；三把冲锋枪射程微收至 `15m / 15m / 16m`；`轨道激光炮` 伤害由 `10×` 回调至 `5×`。
  - **7 项天赋调优**：`阵地核心` 改为所有有限次数的绿色防御战备使用次数 `×2`，圈内自身攻/防/移速 `+5%`、圈外 `-10%`，圈内防御塔攻/防/范围 `+25%`（圈外防御塔保持原本 `100%` 不削减）；`激光瞄准模块` 改为先结算护甲减免再对直射暴击增伤（主/副 `+10%`、支援武器 `+30%`，严守 `1000` 坦克重甲墙）；`重型护甲` 调整为冲刺 `-8%`、减伤 `20%`、免疫击倒；`拾荒者` 常规图改为 `85%` 起步 + 每样本 `+3.5%` 伤害与 `+1%` 移速（上限 `+15%`）并自动回 `1` 格弹药与 `1` 颗手雷，无样本图（报复打击/首领战/无样本自定义任务图）固定 `110%` 伤害与 `+5%` 移速；`轨道火力权限` 新增红战备爆炸半径 `+15%`；`机动车驾驶证` 新增所驾驶载具/机甲减伤 `20%`；`静默协议` 新增进入烟雾弹/烟雾弹幕区域立即进入隐身（每团烟雾限触发 `1` 次）。
- **界面优化 / UI Improvements**
  - **修正参数详情弹窗自适应**：支持复古滚动条、窗口拖动与屏幕高度自适应，长文本不再超出屏幕。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
