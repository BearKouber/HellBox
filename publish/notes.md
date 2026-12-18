Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.14）/ What's Changed (vs V1.20.14)

- **核心崩溃与缩放实战 Bug 修复 / Crash & Body-Scale Gameplay Fixes**
  - **轨道激光炮概率闪退修复**：修复 `HomingComponent` 异步 PhysX 回调在激光到期销毁后仍调用原版回调访问死单位导致 C++ 闪退的问题（改用弱引用状态 + 存活/到期前置护栏），并补齐不依赖 `custom_modifiers` 的独立 `Quaternion.look(0,0,0)` 零向量防崩保护。
  - **缩放 EXO-48 / EXO-51 机甲炮无伤害修复**：修复场上有缩放载具时将所有负值 `ray_source_offset.z` 一刀切改为 `+0.2`，导致 EXO-48「黑曜石」/ EXO-51「伐木工」机炮子弹向下扎地无伤害的问题；改为仅对高度反补过的缩放车顶炮塔还原原版 `base.z` 俯仰角，同时修正迷你机甲起射高度，兼顾 2.5× 炮塔防上飘与 0.4×/1.0× 机甲精准命中。
  - **缩放载具炸毁活人飞虚空修复**：修复缩放载具摧毁时未判断乘员是否阵亡、误把存活/紧急弹射乘员当尸体锁进地图外虚空 45 秒的问题（仅已阵亡乘员走安全飞尸，存活乘员安全解绑，并在飞尸步进加入活人自动释放兜底，同步兼容回放 Seek）。
  - **跳包与上车「随地大小变」修复**：收紧出生过场判定，排除跳包（`CharacterStateJump`）与上车插值（`enter_vehicle_interpolation`）并按单位锁存出舱完成态，彻底解决 2.5× 巨人跳包或上车时瞬间缩回 1.0× 再弹回的问题。
- **敌军攻击附魔（剧毒）修复与参数滑块细化 / Poison Enchant Fix & Fine-Grained Sliders**
  - **敌军剧毒附魔修复**：`k16_enchant=poison`（及 `mix` 毒火随机的毒分支）改为同时附加 `poison_medium_damage`（持续掉血）与 `poison_slow`（60% 毒液减速），补齐敌方手雷/投射物来源兜底识别，并将触发概率下限与步长细化为 **5%～100%（步长 5%）**。
  - **客户端 & 网页工坊滑块步长全面细化**：73 项控件参数、自定义天赋/武器改造词条与网页工坊旧特性卡全面细化（百分比统一支持 **5%** 步长，常见倍率支持 **0.05× / 0.1×** 步长，告别 20%/25% 粗跳档，100% 兼容旧分享码）；网页工坊数值徽章支持点击直接输入精确数字。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
