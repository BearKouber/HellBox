Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.9）/ What's Changed (vs V1.20.9)

- **修复怪物平衡与工坊配怪触发警报闪退 / Fixed Better Enemy Balance & Workshop Alarm Crash**
  - 修复开启「更好的怪物平衡」或工坊自定义 N12～N15 警报波次后，触发警报瞬间因波次事件缺少 `distance`/`delay` 及 `duration` 位置错误导致的闪退（`encounter_manager.lua: attempt to perform arithmetic on field 'distance'`）。
  - 修复在 HellBox 自由选图（Autohost）中「更好的怪物平衡」巡逻增强未生效的问题（仅排除真正的新兵训练营与试炼场）。
- **「更好的怪物平衡」N12～N15 巡逻系统重做：威胁分预算制整队替换 / Reworked N12–N15 Patrols with Threat-Score Budget**
  - 全三族 N12～N15 巡逻改为「随机人数（3~5 / 4~6 / 4~6 / 5~7 只）+ 威胁分预算窗口（7~12 / 9~15 / 10~18 / 13~21 分）+ 必带 1~2 随机警报员 + 概率中型头目（25%~50%）与重型（N14 15% / N15 25%）+ 实战非重型随从池」整队生成，兼顾多兵种压迫感与杜绝低级炮灰或肉盾超标。
  - 新增排队与在场双重同屏安全帽（按 `get_active_players()` 精准判定：巡逻头目与重型各自单人最多 1 只、多人最多 2 只），并让生化步兵战车巡逻严格保持 `max_spawned=1` + 轻量步坦护卫，彻底解决未拉警报时多盾哥 / 多坦克扎堆问题；光能警报员统一升级为 1~2 只带盾看守者 / 黑曜石。
- **音乐引擎伪装格式自动兼容与试听报错提示 / Music Engine Magic-Byte Sniffing & Auto-Transcode**
  - 导入或播放音频时自动按文件头识别实际编码（兼容扩展名为 `.m4a` 但实为 Ogg/FLAC/WAV 等伪装文件），Win10 原生解码器不支持时自动调用本机 `ffmpeg` 后台转码缓存并无缝播放；试听失败时实时弹出清晰原因提示。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
