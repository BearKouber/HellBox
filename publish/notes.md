Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.5）/ What's Changed (vs V1.20.5)

- **新增「音乐」页面（独存音乐 & 车载音乐） / New Music Page (Last-Stand & Vehicle Radio)**
  - **独存音乐**：任务中场上仅剩 1 名潜兵存活时自动播放（内置默认曲目《雨爱》），支持选择触发对象（仅自己 / 任何人 / 仅队友）、自定义导入音频、勾选曲目、指定默认曲目及只播默认 / 顺序轮换 / 随机播放。
  - **车载音乐**：驾驶运兵车 APC / 浩劫 HAV / 堡垒坦克 / 铁锤摩托车（可选含机甲与副驾）时自动播放，支持自行导入曲库、播放模式、优先级与音量调节。
- **体型缩放严格目标隔离、披风修复与声线联动 / Strict Scale Target Isolation, Cape Fix & Voice Pitch**
  - **彻底修复体型缩放串味（军团士兵手榴弹等非设定对象）**：投射物归属升级为 4 重识别（引擎 64 位 `#ID` 哈希 + `Unit.is_a` + `settings_path` + `LuaSettingsManager`）+ 潜兵单兵投掷物严格白名单，永久隔离军团士兵手榴弹、光能幻术师/Boss 炸弹、榴弹炮台弹、机甲导弹、地雷、空袭与轨道打击；设定对象为潜兵时绝不波及其他对象，设定对象为敌军时绝不波及潜兵。
  - **修复存活潜兵披风动态刚体误拦截 & 体型声线变调**：排除存活期 16 根动态披风物理刚体防止误拦缩放，同时新增潜兵体型联动声线变调（巨人低沉 / 迷你尖锐，复位 1.0× 或离局自动归零）。
  - **灵魂互换优化**：允许操作任务终端的潜兵参与互换并自动安全中止终端交互（乘车仍禁换），新增 HUD 倒计时提示。
- **烟雾手雷 3 秒持续浓烟、全链路防崩与自动更新 / 3s Smoke Cloud VFX, Stability & Auto-Update**
  - **手持烟雾手雷视觉升级**：新增 3 秒定制持续烟云粒子（`v6_enemy_ring_smoke3s`），起爆仅播 1 次爆烟并平滑维持 3 秒浓烟，彻底消除重复「炸三下」观感，同时保持原版 12～14s 烟雾炮击不变。
  - **原生 C++ 防崩护盾扩展**：`HellBoxBus` 新增 `Unit.get_data` / `Unit.has_data` 存活护盾；加固自定义天赋（遗留 DoT / `glass_down` 走原版 `set_hitpoints`）与战绩统计（`hellbox_results`）防销毁单位空指针闪退。
  - **新架构全数据版自动更新**：支持保留 `private/` 叠加目录的新架构开发者全数据版自动更新。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
