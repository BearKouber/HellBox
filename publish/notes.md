Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.11）/ What's Changed (vs V1.20.11)

- **修复炮击类战备（导弹弹幕 / 轰鸣者火力网 / 烟雾炮击 / 静电防护导体）召唤闪退 / Fix CTD When Calling Artillery Stratagems**
  - 修复 V1.20.11 中 `ArtilleryComponent.setup_slave` 包装 `PhysicsWorld.make_raycast` 时补传第 6 个 `nil` 参数，导致引擎 C++ `lua_tolstring` 空指针硬闪退的问题（未开启体型缩放时直接早退走原版，开启缩放时严格透传原始实参个数）。
  - 同步为 `World.spawn_unit` 临时包装改用变参透传，杜绝给引擎 C++ API 补尾随 `nil` 参数。
- **修复桌面端战绩流编码报错 / Fix Results Feed UTF-8 Decode Error**
  - 读取 `hellbox-results-feed.txt` 增加 `errors="replace"` 容错，避免个别损坏字节导致桌面端日志刷屏报错。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
