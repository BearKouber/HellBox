Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.4）/ What's Changed (vs V1.20.4)

- **彻底修复联机体型缩放闪退（更大潜兵 / Mini 潜兵） / Fix Co-op Scale Crash**
  - **修复 `Unit.is_a` 原生 C++ 空指针闪退**：定位并修复开启体型缩放后队友进房落地触发已销毁单位查询导致崩溃的问题，新增全局 `Unit.is_a` 存活护盾并补齐抛射物归属链存活校验。
  - **修复远端布娃娃与远端缩放拦截**：补充 `CharacterComponent.rpc_animation_event` 远端布娃娃缩放复位，并修正动态刚体检测逻辑（区分静态碰撞体与动态刚体），确保联机队友正常缩放不闪退。
- **修复敌人光圈换色无效 & 指针页已应用检测 / Fix Aura Ring Recolor & Applied-State Detection**
  - **修复光圈游戏内无效果**：升级敌人光圈补丁至 `v5_enemy_ring`，生成去色灰度扩散环贴图并注册至启动包清单，同步着色双发射器全部生命周期颜色关键帧并移除对非颜色 shader 参数的误覆写。
  - **指针 / 光圈已应用置灰检测**：选中样式与游戏当前已安装设置一致时，应用按钮自动置灰并显示「当前已是此颜色」，切换其他颜色或参数后立即恢复可点击。
- **战绩页 & 开发者数据页优化 / Results Page & Dev Data Editor Improvements**
  - **返回保留滚动位置**：从战绩详情卡片返回列表后停留在打开前的滑块位置，不再置顶。
  - **按底色区分战绩类型**：普通模式保持原底色，他人分享（浅蓝底，移除列表行「分享」徽章、保留详情页「他人分享」）、多人拓展 5～13 人（淡紫底）、开启玩法/修正参数（暖杏黄底）一眼区分；补齐玩法页/修正参数战绩写入与闪退局局内实时统计恢复。
  - **开发者数据页支持点击手输数值**：所有滑条右侧数值支持直接点击手动输入具体数值，同时保留滑动条拖拽。
- **军刀改动、局内计时与自动更新 / Saber, Mission Timer & Auto-Updater**
  - **军刀友伤与全无刺刀武器默认军刀**：军刀支持造成友伤；副武器装备军刀时，所有无刺刀武器（含战备支援武器）近战默认触发军刀挥砍。
  - **局内任务计时器**：按 Tab 显示任务列表时，在顶部新增本局已用时间（`TIME MM:SS`）。
  - **自动更新加速**：支持优先经官网加速镜像检查与一键自动更新（失败自动回退 GitHub）。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
