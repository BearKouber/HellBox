Download **HellBox-@VERSION@.zip**, extract the whole folder anywhere (not into `C:\Program Files`), close the game, run `HellBox.exe`, and turn on **Core** at the top-right bar. Details are in `README.txt` inside the zip.

下载 **HellBox-@VERSION@.zip**，整个文件夹解压到任意位置（别放 `C:\Program Files`），关闭游戏后打开 `HellBox.exe`，打开顶栏右上角 **「核心」** 开关即可。详细说明见压缩包里的 `README.txt`。

### 更新说明（相较于 V1.20.15）/ What's Changed (vs V1.20.15)

- **修复复活空投舱提前受击（K02 能量护盾）/ Fixed Respawn Drop Pod Early Hit (K02 Shield)**
  - 修复开启「人手能量护盾（E008）」或「过量治疗转护盾（E009）」时，首次空投或死亡增援在空投舱过场保护期内提前开盾创建护盾碰撞体、导致尚未落地就提前掉盾/扣血的问题；现严格等到退出出舱过场且角色身体碰撞恢复后再首次开盾（后续跳包、上下车沿用原逻辑，每次增援独立重新等待）。
- **「更好的怪物平衡」巡逻与上限全面调优 / Better Enemy Balance Patrol & Cap Tuning**
  - **回归原版同屏与巡逻上限**：不再将全局上限抬至 30～40，全面回归原版（全局 16、巡逻 虫 9 / 生化 8 / 光能 6、警报 12），警报期场上 ≥ 6 怪时巡逻主动让路预留 10 空位防卡重甲，解决高难怪量偏多的问题（玩家在出怪页或工坊自设更高上限仍照常生效）。
  - **稀有重甲/高危精英巡逻概率降至 3%～5%**：将虫族触手怪（刺钉虫）移出普通巡逻池并归入稀有精英；N12～N15 巡逻队单队人数收紧至贴合原版体量（虫/生化 2~4 只、光能 2~3 只、生化步战车配 0~1 护卫），95%～97% 情况纯随机抽取普通怪，仅 3%～5% 小概率单次互斥出 1 只高危精英或重甲（虫族指挥官/触手怪/巨兽、生化盾哥/首领、光能小/大轮椅），并带合并同屏安全帽（单人限 1 / 多人限 2），告别巡逻刷出一群触手怪、大轮椅或盾哥压境。
  - **N12～N15 警报与报复波次收紧对齐原版**：三族单波总数统一收紧至 **4～8 只**，完美适配原版 16/12 上限，顺带修复旧版光能 N15 顶配波 13 只超过原版警报上限 12 的死锁隐患。

---

- 官网主页 / Website: https://hellbox.auroraascent.cyou
- 使用说明书 / User Guide: https://hellbox.auroraascent.cyou/guide
- 官方平衡图鉴 / Official Balance: https://hellbox.auroraascent.cyou/balance
- 在线参数工坊 / Web Workshop: https://hellbox.auroraascent.cyou/workshop
- 社区玩法排行榜 / Leaderboard: https://hellbox.auroraascent.cyou/leaderboard

Built by GitHub Actions from this tag's source ([build log](@RUN_URL@)).

SHA-256 (HellBox-@VERSION@.zip): `@SHA256@`
