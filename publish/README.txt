HellBox V1.20.16
================

作者：07
官网发布页（官网下载）：https://hellbox.auroraascent.cyou
使用说明书（安装 / 生效规则 / 导入教程 / FAQ）：https://hellbox.auroraascent.cyou/guide
在线参数工坊：https://hellbox.auroraascent.cyou/workshop
社区玩法排行榜：https://hellbox.auroraascent.cyou/leaderboard
官方平衡图鉴：https://hellbox.auroraascent.cyou/balance
GitHub 下载（Releases）：https://github.com/BearKouber/HellBox/releases

HELLDIVERS（1 代）免费开源 MOD 工具箱：200+ 项自定义修正参数、网页工坊与分享码、
13 人联机与分头行动、原版引擎对局回放、选图、其他战线、指针替换、光圈配色与 QoL 修复。

【V1.20.16 改了什么】（和 V1.20.15 比）
- 修复复活空投舱提前受击（K02 人手能量护盾 / 过量治疗转护盾）：
  · 修复开启 K02「人手能量护盾」或「过量治疗转护盾」时，首次空投/死亡增援在出舱过场保护期提前创建护盾碰撞体导致尚未落地就掉盾/扣血的问题；现严格等到退出出舱过场且角色身体碰撞恢复后再首次开盾（跳包/上下车沿用原逻辑，每次增援独立重新等待）。
- 「更好的怪物平衡」回归原版上限与巡逻稀有重甲概率调优：
  · 全面回归原版同屏上限（全局 16、巡逻 虫9/生化8/光能6、警报 12），警报期场上 ≥ 6 只怪时巡逻主动让路预留 10 空位防卡重甲，解决怪量偏多问题（自定义更高上限仍照常生效）。
  · 虫族触手怪（刺钉虫）移出普通巡逻池；N12～N15 巡逻单队人数收紧至贴合原版体量（虫/生化 2~4 只、光能 2~3 只、生化步战车配 0~1 护卫），95%～97% 情况纯随机抽取普通怪，仅 3%～5% 小概率单次互斥刷出 1 只稀有精英或重甲（指挥官/触手怪/巨兽、盾哥/首领、小/大轮椅）并带合并同屏安全帽（单人限 1 / 多人限 2），彻底解决巡逻出一群触手怪、大轮椅或盾哥的问题。
  · N12～N15 警报与报复波次单波总数收紧至 4～8 只，完美适配原版上限并修复旧版光能 N15 顶配波 13 只超上限死锁。

【V1.20.15 改了什么】（和 V1.20.14 比）
- 核心崩溃与缩放实战 Bug 修复：
  · 修复轨道激光炮（stratagem_orbital_strike）使用后到期瞬间因异步 PhysX 回调访问已销毁单位触发的概率 C++ 闪退，并补齐不依赖 custom_modifiers 的独立零向量防崩保护。
  · 修复场上有缩放载具时，EXO-48「黑曜石」/ EXO-51「伐木工」机甲炮因原生负值 ray_source_offset.z 被误改 +0.2 导致子弹向下扎地无伤害的问题，同时保持 2.5× 车顶炮塔防上飘与迷你机甲起射高度修正。
  · 修复缩放载具炸毁时未判断乘员存活、误将存活/紧急弹射乘员当尸体锁进地图外虚空 45 秒的问题（仅已阵亡乘员走安全飞尸，存活乘员安全解绑，同步兼容回放 Seek）。
  · 修复 2.5× 巨人潜兵使用跳包或上车插值被误判为出生过场导致瞬间缩回 1.0× 再弹回的「随地大小变」问题。
- 敌军攻击附魔（剧毒）修复与参数滑块细化：
  · 修复敌军攻击附魔选择「剧毒」时伤害过低且无减速的问题，现同步附加持续掉血（poison_medium_damage）与 60% 毒液减速（poison_slow），补齐敌方手雷/投射物兜底识别；触发概率调整为 5%～100%（步长 5%）。
  · 全面细化客户端与网页工坊 73 项控件、自定义天赋/武器改造与特性卡的百分比/倍率滑块步长（百分比 5%、常见倍率 0.05×/0.1×，100% 兼容已有分享码）；网页工坊支持点击数值直接输入。

【V1.20.14 改了什么】（和 V1.20.13 比）
- 「更好的战略配备」武器与天赋平衡调整：
  · SG-225 破裂者：移除满级飞镖弹的「不可阻挡（unstoppable）」穿透属性，保持枪械间平衡。
  · M-25 雷鸣迫击炮：升级后单弹匣由 4 轮（12 枚）调整为 3 轮（9 枚），未升级（2 轮 / 6 枚）保持不变。
  · 拾荒者：新增换弹速度与回血速度（被动自回 + REP-80/天使治疗，绝不放大倒地失血），与血量等全属性同步按 85% 起手 + 每样本 +3%（无上限）缩放，无样本地图固定 110%。
  · 装填大师：新增脱手自动换弹被动——未拿在手中的个人武器（主/副/支援，不含载具）满 5 秒自动消耗备弹换满弹（多弹武器需剩余弹量 <50%，切回手里重置计时，不影响载具）。
- Tab 任务列表新增 Boss 入侵实时计数：
  · 开启 Boss 入侵时，按 Tab 在右上角任务列表正下方新增对齐原版样式的「Boss入侵」计数行（同杀怪 180 任务样式显示 当前/阈值，到达阈值刷出 Boss 后立即刷新归零进入下一轮；支持击杀触发、定时触发与 Boss 连战，并实时同步给联机客机）。
- 核心机制与稳定性修复：
  · 修复装备「机动车驾驶证」或「阵地核心」时，在冷却期间死亡复活把剩余翻倍战备次数吞掉的问题。
  · 修复大体型下 NUX-223 地狱火炸弹 [E] 交互键无法按到的问题。
  · 修复跳包无视地形限制可跳出报复关围墙/越界落点的问题，恢复原版平地与防穿墙限制并保留大体型/分屏正常起跳。
  · 修复拖动回放进度条（Seek）时因 PhysX 粒子/单位重复销毁触发的 C++ 闪退。
  · 修复爆炸重入 PhysX 回调隐患，完善「真无敌」在载具爆毁与远端友伤下的安全弹射保命逻辑。
- 桌面端工坊、战绩与提示优化：
  · 发行版开放独立「工坊」参数草稿工作台（10 大分类自由配置与导出分享码加入玩法页，支持从玩法页卡片一键载入工坊继续编辑）。
  · 战绩页支持自定义历史战绩与 .nrec 录像保留局数上限（50～500 局、手输或无上限）。
  · 每次升级新版本自动刷新所有「不再提醒」状态（需在新版重新勾选）；战绩/回放页的 AI 潜兵回放征集提示取消「不再提醒」。

【V1.20.13 改了什么】（和 V1.20.12 比）
- 体型缩放全武器 / 特效 / 丢弃装备全面修复与升级：
  · 修复大体型下榴弹发射器炮台落地卡死、载具未同步缩放，以及迷你体型下榴弹炮台不攻击目标的问题。
  · 全部武器、喷火/毒喷、激光、电弧、近战、维修枪（REP-80）、无人机与爆炸范围支持双向等比例缩放（迷你缩小 / 巨人放大）；喷火与毒喷特效喷柱同步按体型缩放，并修复与「更好的天赋」联动时的双重缩放问题；爆炸特效按范围自动分档匹配，迷你地雷防埋地抬升清晰可见。
  · 丢弃的三号位支援武器与背包按最后丢弃者体型显示（小体型丢下为小、大体型捡起再丢下为大、1.0× 队友丢下恢复原版）。
- 单发换弹自动装填 & 经典 Bug 修复：
  · 「建构自动装填」升级为「单发换弹自动装填」，同时适配 M2016 建构与 M25 重击者（仅对自己生效，开一发自动装一发，被打断后立即可续装）。
  · 修复开启「防换弹前滑」时按住冲刺/移动依然前滑的问题。
  · 修复分屏 + 大体型携带跳包无法起跳的问题。
  · 修复多人联机中增援复活球丢出进 CD 但队友长时间不降落的卡复活问题。
- 回放与观战稳定性修复：
  · 修复观战与拖进度条（Seek）时因命数切换或任务发现提示触发的 nil 比较闪退。
  · 修复拖进度条后已闭合空投仓残留红色 T 形占位箭头模型的问题。
- 桌面端优化：官方玩法卡说明随新版自动同步（保留用户开关状态与排序）。

【V1.20.12 改了什么】（和 V1.20.11 比）
- 修复召唤炮击类战备直接闪退（热修）：
  · 修复 V1.20.11 中 ArtilleryComponent.setup_slave 拦截 PhysicsWorld.make_raycast 时多传第 6 个 nil 参数，导致召唤导弹弹幕、轰鸣者火力网、轰鸣者烟雾炮击、静电防护导体时触发引擎 C++ 空指针硬闪退的问题（未开启体型缩放时直接早退走原版，开启缩放时严格透传原实参个数）。
  · 同步修复 World.spawn_unit 临时包装的变参透传，杜绝给引擎 C++ 接口补尾随 nil。
- 修复桌面端读取战绩流偶发 UTF-8 解码刷屏报错（hellbox-results-feed.txt 增加 errors="replace" 容错）。

【V1.20.11 改了什么】（和 V1.20.10 比）
- 巨人 / 迷你潜兵全套同步缩放（空投舱、装备、战备与载具）：
  · 空投舱（降落/出舱/砸地范围）、随身武器与补给箱内装备、红战备（核弹/空袭/轨道打击弹头与爆炸范围）、绿战备（炮台/地雷/磁暴塔/干扰器/地狱火等）及全部载具/机甲/摩托/AT-47 均按呼叫者体型自动同步缩放（系统空投保持 1.0×，混编局互不污染），并在载具生成第 0 帧抢先缩放。
  · 修复巨人潜兵扫雷器浮空扫不出地雷、核弹缩放闪退、坐 AT-47/摩托披风复现及上下车缩放闪烁，全面适配全载具多座位交互提示与受阻下车脱困半径。
- 彻底根治缩放潜兵死亡 1 帧卡死 + 变形体型夸张飞尸演出：
  · 缩放潜兵死亡彻底绕开原生 PhysX 18 关节布娃娃卡死，稳 144 FPS 零卡顿；保持变形后的巨人/迷你身材进行 3D 抛物线飞尸与翻滚弹跳，完整适配核弹/空袭/手雷爆炸、冲锋虫冲撞、生化坦克/友军载具碾压与空投仓砸击（1.0× 普通潜兵完全保持原版布娃娃）。
- 地狱火炸弹 Boss 伤害适配、多人地图置中开关与回放升级：
  · 地狱火炸弹（Hellbomb）对三族 Boss 造成无视护甲/护盾的 max(25000, Boss 最大血量 × 25%) 伤害（普通单位保持原版）。
  · 联机页「状态栏」新增「多人地图置中」开关（默认开启，可随时关闭恢复原版面板内展开地图）。
  · 回放跟随镜头恢复原版 1× 顺滑阻尼，补齐回放载具体型同步记录与敌怪濒死血量线还原。

【V1.20.10 改了什么】（和 V1.20.9 比）
- 修复「更好的怪物平衡」与工坊配怪触发警报闪退 + 自由选图巡逻未生效：
  · 补齐 N12～N15 警报波次事件中的 distance / delay 字段并将 duration 移至波次顶层，修复拉警报瞬间闪退。
  · 修复通过 HellBox 自由选图（Autohost）开图时巡逻增强未生效的问题（仅跳过真正的新兵训练营与试炼场）。
- 升级「更好的怪物平衡」N12～N15 巡逻系统（威胁分预算制整队替换）：
  · 全三族 N12～N15 巡逻改为随机人数（3~5 / 4~6 / 4~6 / 5~7 只）与威胁分预算窗口（7~12 / 9~15 / 10~18 / 13~21 分），每队必带 1~2 只随机警报员（虫族侦查/先驱/暗影、生化班长/带盾、光能看守者/黑曜石），中型头目（25%~50%）与重型（N14 15% / N15 25%）改为概率抽取，余位由实战非重型随从池按预算补齐。
  · 新增排队 + 在场双重同屏安全帽（单人最多 1 头目 / 1 重甲，多人最多 2 头目 / 2 重甲，三族同屏全局共享），生化坦克巡逻严格保持 max_spawned=1 + 轻量步坦护卫（0~2 / 1~2 名中坚步兵），彻底避免未拉警报时多盾哥 / 多坦克同屏扎堆。
- 音乐引擎兼容性升级：
  · 自动按文件头魔数识别实际音频编码（解决伪装 .m4a 等扩展名与真实封装不一致导致无法播放的问题），原生解码器不支持时自动调用本机 ffmpeg 转码缓存播放；试听失败实时弹出友好报错提示。

【V1.20.9 改了什么】（和 V1.20.8 比）
- 紧急修复进游戏按一下地图立刻闪退的问题：
  · 修复 V1.20.8 中 Hud.draw_map 定参包装少传第 6 参数导致的 lua/hud/hud.lua 报错闪退。
- 同步修复两处同源丢参隐患：
  · 补齐近战敌军出招（EnemyUtility.walk_towards_target_and_melee，6 参）与潜兵飞扑/鱼跃（CharacterStateDodge.on_enter，5 参）的完整参数透传，提升局内稳定性。

【V1.20.8 改了什么】（和 V1.20.7 比）
- 「更好的怪物平衡」全面重做：
  · 取消多人全局 1.25× 敌军移速，保留原版敌军机动节奏。
  · N12～N15 三族巡逻队升级为「保留原巡逻 + 1 固定头目 + 全非重型兵种等概率随机池（排除原巡逻重复兵种）」：N12=1+1、N13=1+2、N14=1+4、N15=1+1重甲+4随机（虫族巨兽 / 生化首领 / 光能决策者）；全队同点内环紧刷、同步起步弹性队列同行、遇敌/警报全队联动相互掩护（修复原版生化巨型者巡逻原地不动），协同抬高上限至 30/33/38/42 且警报期主动让路防卡重甲。
  · 重做 N12～N15 正常关卡警报与报复打击三族波次（N1～N11 保持 100% 原版、拉开 N12 与 N11 差距）：重甲核按 1~2 → 2 → 2~3 → 3 梯次递增，带回全族中轻甲火力/突击/控场兵种协同配伍，告别单兵种纯堆怪。
- 官网工坊新增「N12～N15 快捷配怪」自定义修正参数：
  · 支持按 N+N 快捷配置三族 N12～N15 巡逻固定兵种与随机抽奖池，并按轻/中/重档位自由编辑警报与报复波次（支持一键套用官方模板微调，分享码直接导入客户端生效）。
- 三族混编报复关升级：
  · 报复关开启三族混编时升级为各参战阵营按当前难度各自独立并行出完整波次，击杀目标数自动按参战阵营数翻倍（2 族 ×2 / 3 族 ×3）。
- 巨人模式修复 & 零 GC 深度帧率优化：
  · 修复巨人模式潜兵死亡/复活瞬间卡成 1 帧、联机掉帧与闪退的问题。
  · 将多层嵌套的 HealthComponent.command_master 合并为单层总线分发，并清理控件、天赋、13 人房与 .nrec 录屏热路径的每帧临时表与闭包分配（录屏与回放格式 100% 不变，高难联机更流畅）。

【V1.20.7 改了什么】（和 V1.20.6 比）
- 新增「三族怪物混编」与三族 Boss 轮换 / 三王同屏：
  · 桌面端与官网工坊新增「三族怪物混编（跨阵营联合入侵）」特性卡，支持虫族 / 生化人 / 光能者在巡逻队、警报增援、报复关中跨阵营同图混战，可自由选择混编阵营、外族比例与按波/波内大乱斗，开启巡逻混编时自动优化共享巡逻上限与同屏怪上限（单人可直接玩，联机需开启多人拓展防野人缺包）。
  · 「Boss 入侵」支持三族 Boss 洗牌轮换与三王同屏：默认开启三族混编时自动按混编阵营轮换 Boss，也可独立选「三族 Boss 混出」或「仅当前地图阵营」；Boss 血条名称按游戏客户端语言自动本地化显示。
- 12 项底层帧率优化（彻底解决大怪潮掉帧）：
  · 移除高频引擎 API 全局包装、消除每帧热路径临时闭包与临时表分配、新增帧级缓存、按需装卸回放钩子并降低主线程磁盘 I/O 频次，显著提升高难大怪潮与联机房流畅度。
- 更好的战备平衡、烟雾雷与选图体验升级：
  · 拾荒者重做为全属性成长天赋：开局伤害 / 血量 / 承伤 / 移速 / 战备冷却统一 85% 起步，拾取样本后全维度持续成长（移除移速上限）。
  · 机动车驾驶证所有载具/机甲使用次数翻倍并补齐防连丢冷却（机甲与装甲车 180s、神锤摩托 90s）；阵地核心炮台使用次数翻倍。
  · 轨道激光炮索敌范围扩大 1 倍（15m → 30m，敌军与任务建筑同步生效）。
  · 修复手持烟雾手雷未命中定制烟云的问题并调优为 2.1s～3.0s 自然淡出；自由选图大图恢复按难度正常生成样本。
- 灵魂互换与回放稳定性修复：
  · 灵魂互换支持倒地潜兵参与，并升级为同帧同时互换位置（消除先后瞬移卡顿感）。
  · 修复回放中快进或观看 Boss 局 / 跨阵营混编录像时的缺包闪退问题。

【V1.20.6 改了什么】（和 V1.20.5 比）
- 新增「音乐」页面（独存音乐 & 车载音乐）：
  · 独存音乐（`music/solo/`）：场上仅剩 1 名潜兵存活时自动播放（内置默认《雨爱》），支持筛选触发对象（仅自己 / 任何人 / 仅队友）、自定义导入多首音频、勾选曲目、指定默认曲目与只播默认 / 顺序轮换 / 随机播放。
  · 车载音乐（`music/car/`）：驾驶运兵车 APC / 浩劫 HAV / 堡垒坦克 / 铁锤摩托车（可选含机甲与副驾）时播放，支持自行导入曲库、优先级与音量调节。
- 体型缩放严格目标隔离、披风修复与声线联动：
  · 彻底修复变大变小波及军团士兵手榴弹、光能幻术师/Boss 炸弹、榴弹炮台弹、机甲导弹、地雷、空袭与轨道打击等非设定对象的问题：升级为 4 重识别（引擎 64 位 `#ID` 哈希 + `Unit.is_a` + `settings_path` + `LuaSettingsManager`）+ 潜兵单兵投掷物严格白名单，确保设定对象为潜兵时绝不作用于其他对象，设定对象为敌军时绝不作用于潜兵。
  · 修复存活潜兵自带 16 根动态披风物理刚体导致被误拦缩放的问题，同时新增潜兵体型联动声线变调（放大低沉 / 缩小尖锐，复位 1.0× 或离局自动归零）。
  · 灵魂互换优化：支持正在按任务终端的潜兵参与互换并安全中止终端交互（乘车仍禁换），新增 HUD 倒计时提示。
- 手持烟雾手雷视觉、稳定性与自动更新优化：
  · 手持烟雾手雷升级为 1 次爆烟 + 3 秒定制平滑持续浓烟（`v6_enemy_ring_smoke3s`），消除原分段续播的「炸三下」观感，同时保持原版 12～14s 烟雾炮击不变。
  · `HellBoxBus` 扩展 `Unit.get_data` / `Unit.has_data` 全局存活护盾，同步加固自定义天赋（遗留 DoT / `glass_down` 走原版 `set_hitpoints`）与战绩统计防已销毁单位空指针闪退。
  · 支持保留 `private/` 叠加目录的新架构开发者全数据版自动更新。

【V1.20.5 改了什么】（和 V1.20.4 比）
- 联机体型缩放闪退彻底修复（更大潜兵 / Mini 潜兵）：
  · 定位并修复队友进房落地时触发 `Unit.is_a` 对已销毁单位解引用空指针导致的原生 C++ 闪退，新增全局 `Unit.is_a` 存活护盾并补齐抛射物归属查询的存活校验。
  · 修复远端队友死亡切布娃娃未先复位缩放（`CharacterComponent.rpc_animation_event`）及静态碰撞体误判导致远端队友无法缩放的问题。
- 敌人光圈换色修复 & 指针页体验升级：
  · 修复「光环与冠军怪光圈颜色」在游戏内不生效的问题（升级为 `v5_enemy_ring`：为原版青蓝扩散环贴图生成纯灰度版并登记进启动包清单，同步着色双发射器全部生命周期关键帧，不再误写 shader 浮点参数）。
  · 指针与光圈新增「当前已是此颜色」检测：选中与游戏内已安装一致的样式时按钮自动置灰禁用，切换后恢复可点。
- 战绩页 & 开发者数据页优化：
  · 点开战绩卡片返回列表后保留原滑块滚动位置，不再自动置顶。
  · 列表行按底色区分：普通模式保留原底色、他人分享用浅蓝底（去掉列表行「分享」提示，详情页保留「他人分享」）、多人拓展（5～13 人）用淡紫底、开启玩法/修正参数用暖杏黄底；同时补齐游戏侧玩法页/修正参数战绩标记与闪退局实时统计恢复。
  · 开发者模式「数据修改」页所有滑条数值支持点击后直接手动输入，同时保留原有滑动条拖拽操作。
- 军刀、局内计时与自动更新：
  · 军刀开放友伤；副武器装备军刀时，所有无刺刀武器（含支援/战备武器）近战默认挥砍军刀。
  · 对局内按 Tab 查看任务列表时，在任务栏顶部显示本局已用时间（`TIME MM:SS`）。
  · 接入官网加速镜像自动更新检查与一键自动更新。

【V1.20.4 改了什么】（和 V1.20.3 比）
- 战绩页体验升级（他人分享区分、批量删除与已上传标识）：
  · 区分他人分享与自己的战绩：导入的他人战绩/回放在列表中带有浅蓝底色、左侧色条与「分享」徽章，在战绩卡片标题旁显示「他人分享」标签，列表统计栏同步展示他人分享局数。
  · 新增「批量删除」原地多选模式：点击顶栏「批量删除」可像上传回放一样在列表中多选要删除的对局（支持全选 / 全选他人分享 / 清空），确认时明确提示所选战绩条数与附带回放录像条数，默认一键连同回放录像一起删除（也可选择只删战绩留着录像）。
  · 已上传标记与防重传：已上传给作者的战绩在列表与详情卡片中均带有「已上传」底色与标签，并禁止重复上传。
- 联机灵魂互换与天赋 Bug 修复：
  · 修复新版本「灵魂互换（位置互换）」联机中房主换位但客机队友不调换位置的 5 项根因：开局重置互换序号避免重开/跨局序号落后被客机忽略、采用即时物理射线（immediate_raycast）与 1.85m 地面兜底解决客机落点射线失效、开局发送哨兵广播隔离旧大厅残留消息、规范化 LAN PeerID 匹配并改为无条件 0.1s 客机轮询。
  · 修复「静默协议」天赋多手柄/多槽位本地玩家检测中的变量笔误，避免多手柄环境下检测失效。
- 「更好的战备平衡」全面调优与「更自由的战备选择」原版军刀支持：
  · 更自由的战备选择：副武器栏现可直接选择原版军刀；仅在同时开启「更好的战备平衡」时升级为平衡版军刀属性。
  · 武器与战备调优：LHO-63 野营者调整为 325 基础伤害 / 900 暴击伤害；SG-8 制裁者回调为原版 10 颗 × 80 伤害（800 裸伤）并新增小穿甲（armorpiercing）；SG-8S 双重自由保留原版 30° 散布、85 伤害与换弹移速，换弹缩短至 1.3s；三把冲锋枪射程微收至 15m/15m/16m；外层空间轨道激光炮伤害由 10× 回调至 5×。
  · 7 项天赋调优：阵地核心改为所有有限次数的绿色防御战备使用次数 ×2、圈内自身攻/防/移速 +5%（圈外 -10%）、圈内防御塔攻/防/范围 +25%（圈外防御塔恢复原本 100% 不削减）；激光瞄准模块改为先结算护甲减免再对直射暴击增伤（主/副 +10%、支援武器 +30%，不破 1000 坦克重甲阈值）；重型护甲改为冲刺移速 -8%、减伤 20%、免疫击倒；拾荒者改为常规图 85% 起步 + 每样本 +3.5% 伤害与 +1% 移速（上限 +15%）且每次捡样本自动回 1 格弹药与 1 颗手雷，无样本图（报复打击/首领战/无样本自定义图）固定 110% 伤害与 +5% 移速；轨道火力权限新增红战备爆炸半径 +15%；机动车驾驶证新增所驾驶载具/机甲减伤 20%；静默协议新增进入烟雾弹/烟雾弹幕区域立即进入隐身（每团烟雾限 1 次）。
- 界面细节优化：
  · 修正参数导入/查看弹窗新增复古滚动条、窗口拖动与屏幕高度自适应，长条参数明细不再超出屏幕范围。

【V1.20.3 改了什么】（和 V1.20.2 比）
- 体型缩放与灵魂互换专项修复：
  · 修复 WorldManager.update 被其他模块再包装时触发重复挂接，导致自定义修正主循环每帧执行两次（如灵魂互换 20 秒实际每 10 秒触发）的问题。
  · 修复缩小体型下枪械 FirearmComponent.range 被同步缩小导致子弹向下俯射打地、实际命中与伤害感觉偏低的问题（保留激光/喷火/电弧射程跟随）。
  · 修复缩小体型潜兵翻滚或倒地站起重建 c_damage_zone 时碰撞体被烘焙成过矮尺寸，低于敌军 1.0m 视线射线（los_ray）导致除生化狗外全图敌军看不到玩家的问题。
  · 修复军团士兵手雷等 7 类敌军抛射物因无 owner_unit 且网络 owner 为房主而误继承房主玩家体型缩放与投掷/爆炸缩放的问题。
  · 修复放大/缩放体型（如 2.5× 巨人）潜兵死亡触发 ragdoll_die 时直接以缩放骨架进入动态布娃娃引发 PhysX 约束爆炸、导致严重掉帧甚至卡死的问题（主/从端与回放统一在布娃娃前复位 1.0×）。
  · 修复位置互换（灵魂互换）在队友空投舱落地演出等禁换状态下触发换位导致踢人或闪退、同地图重开/热加入吃进大厅残留消息误触的问题（补齐禁换状态过滤、game_id 会话隔离、mover_fits_at 落点校验与仅本地触发的 teleport_cape 披风复位，以及缩放角色重生/下车后当帧隐藏披风）。
  · 完善缩小体型（Mini 潜兵）登撤离飞船补偿：按穿梭机外壳碰撞距离将门区登机半径校准至 2.65m（含两侧舱门骨骼 1.75m 兜底）并复用原版登机回调，彻底解决贴门偶发无法上飞船的问题。
  · 更好的战备平衡：移除军刀/太刀的无视护甲与穿甲属性，基础伤害由 250 提升至 300（配「有力的臂膀」达 400 可破 300 甲首领，同步修复客机强臂联机预测）。
- 对局回放一键直传：
  · 「战绩」页新增「上传回放」原地多选模式（支持全选 / 全选未上传 / 单局上传，确定后可附言备注），自动压缩为 .hbmatch 直传给作者用于 AI 潜兵训练，无需翻墙或登录 Google。

【V1.20.2 改了什么】（和 V1.20.1 比）
- 玩法与平衡架构重构：
  · 移除独立的「难度」页签，难度能力统一归入「玩法」修正参数体系；升级启动时自动将旧「难度」页残留的滑条与阵营增强恢复原版，避免出现关不掉的幽灵难度。
  · 将平衡重做拆分为「更好的战备平衡」与「更好的怪物平衡」两张官方修正参数卡（首次初始化与升级补发默认开启，可自由独立开关）：
    - 「更好的战备平衡」专注我方武器、背包、载具、炮台、战备与天赋重做；
    - 「更好的怪物平衡」包含多人（≥2人）全敌军移速 +25%、生化人带盾军团士兵精准远投、光能全员本体血量 +25%，以及全三族 N12～N15 梯次精锐巡逻队（并行附加在原巡逻队上，按 N12/13/14/15 分别附带 1+0 至 1+3：虫族 1 指挥官 + 0～3 精英、生化人 1 巨型者 + 0～3 屠夫、光能 1 幻光大师 + 0～3 光弃者）。
  · 防卡重甲优化：开启「更好的怪物平衡」的 N12～N15 普通关卡自动复用同屏上限层协同抬高全局与警报上限（27/30/33/36），保证警报重甲恒定拥有 15～18 个净空位，并在警报波次活跃且场上逼近上限时让巡逻队主动让路，不再挤占重甲刷新。
- 超级地球支援自选战备：
  · 「玩法」页开启「超级地球支援」后支持点击「选择战备…」自定义空投战备池（严格按房主已解锁与升级等级生效，支持分享码与恢复默认）。
- 体型缩放与登机/伤害修复：
  · 修复潜兵缩小体型（< 1.0×）时因受击碰撞体缩小而未缩放 Mover 被飞船外壳阻挡，导致贴门无法登上撤离飞船的问题（在飞船着陆开门后对小体型存活非乘车潜兵补做原版等价登机判定，主客机通用）。
  · 战备球落地展开后的信标模型与光柱（正常/危险光柱）均按投掷者体型同步缩放，并优化队友与回放视角下的归属识别与缩放一致性。
  · 修复变大/变小体型下自身爆炸与毒气持续伤害被误屏蔽导致的「偶发免疫毒」与雷鸣无法炸伤自己的问题；将出膛防穿模保护收窄为仅放大体型生效，确保缩小体型贴脸发射正常引爆。
- 多人回放体验改进：
  · 在未开启「13 人房间」时点击多人回放，不再提示关闭游戏重开；改为弹窗说明需开启多人模式并询问是否立即开启，确认后直接热切换开启「13 人房间」并启动回放。
- 核心运行性能优化：
  · 全面精简 Lua 核心每帧热路径（心跳时钟、伤害/移速总线、敌人扫描与 AI 包装、13 个控件子模块、镜头桥接、中文字体缓存与状态轮询），大幅降低未启用功能及大怪潮场景下的 pcall、闭包、临时表分配与磁盘 I/O 开销，在保持原版及全部 MOD 功能不变的前提下提升帧率稳定性。

【V1.20.1 改了什么】（和 V1.20.0 比）
- 闪退与卡死修复：
  · 修复「更好的战备平衡」轨道激光贴近目标时水平速度归零导致引擎 `Quaternion.look(0,0,0)` 闪退（并在 `custom_modifiers` 加纵深保护）。
  · 修复 K29 赏金怪发弹药奖励时传参错误导致背弹药包玩家触发引擎闪退，以及赏金标记与爆炸缩放的 NaN 防护。
  · 修复移速总线异常路径未恢复 `queue_command_master` 可能引发的无限递归卡死，优化多模块运行时热路径性能。
- 模块冲突、VIP 与回放修复：
  · 修复重甲/IFV 增援叠加「冠军怪（K17）」时无冷却/无空间去重导致成堆蓝色战备连续砸在同一点的问题（增加 8 秒冷却、14m/20s 空间去重与防掉坑校验）。
  · 修复作为客机进过 VIP 房后再当房主开房会串入旧镜像 VIP 的问题，以及开关关闭时彻底清理 VIP/大魔王状态与房间广播。
  · 修复开启 VIP 时仅统计已落地角色导致房主 100% 锁定为 VIP 的问题（改为结合大厅成员数等待全员落地 + 真随机选人，大魔王同步支持房主权威广播）。
  · 适配回放中的 VIP / 大魔王 / 玩家体型缩放（`.nrec` 向后兼容尾扩展，并兼容旧录像兜底还原，拖动进度条即时刷新）。
- 体型缩放主客机统一：
  · 统一房主、队友与回放视角下的体型表现：修复战备球/手雷/雷鸣弹/追踪火箭/C4/地雷在队友视角或脱手后变小的问题，以及手持武器/投掷物/背包/搬运物在手中变小或二次放大的问题（严守 PhysX 安全约束）；同步「越打越大」客机视觉与大魔王槽位。
- 平衡调整与 UI 改进：
  · 更好的战备平衡：太刀挥砍可命中范围内所有敌方目标（单刀去重、不伤友军、兼容强壮手臂）；阵地核心赋予全部 5 种防御塔无限使用次数且冷却保持正常。
  · Boss 入侵：Boss 名字按实际文字宽度严格居中于血条正上方，默认血量调整为原血量的 30%。
  · 客机进房详情：客机在「玩法」页可直接点击房主卡片或「查看详细参数」，完整解码并分组展示房主开启的卡片、具体修改项、精确数值与原版对比，支持一键复制明细与导入。

【V1.20.0 改了什么】（和 V1.19.9 比）
- 完整 200+ 元素自定义修正参数体系（K01～K29 控件卡 + 特性卡），「更好的战备平衡」与「更自由的战备选择」双门控解耦，
  阵地核心支持阵地目标 30m 触发与 ±10% 移速加成。
- 话题 C 新增「★ 自定义天赋」（预埋 8 枚战术徽章槽位 + 35 条词条积木，含按持枪人独立生效的穿甲/反重甲、元素弹头、
  射速、精准散布、弹匣容量、实弹穿透与阵地/架枪/残血等 6 种触发条件，不污染队友同款枪，主客机双端同步）。
- 官网在线工坊（https://hellbox.auroraascent.cyou/workshop）全面开放四大定制模块：
  ★ 自定义天赋、⚔ 武器改造（39 把武器）、🛰 战备改造（55 项红/绿/蓝/载具/黄战备）、☠ 自定义难度（不分难度直接替换巡逻/增援 + 37 种单怪精调），
  均可一键生成 H1 / 81 分享码导入到客户端「玩法」页。
- 联机门禁与换房主规则完善：启用任何修正参数或玩法时自动拦下未开 HellBox 的普通玩家；客机进 HellBox 房自动同步房主镜像（免手动导码）；
  进普通玩家房自动暂停全部魔改按原版运行；中途房主掉线换房主自动沿用原房主配置打完本局。
- 官网新增「使用说明」页面（https://hellbox.auroraascent.cyou/guide），涵盖安装、生效时机与常见问答。

【V1.19.9 改了什么】（和 V1.10 比，1.11～1.19.8 的改动一起算）
- 界面重新排过：左边分「出发前（选图 / 玩法 / 难度 / 联机）」「常驻（Mod / 画面 / 指针）」「我的（昵称 / 潜兵 / 战绩）」三组，
  「核心」开关挪到顶栏右上角；原「功能」页改名「Mod」；显示和性能合成「画面」页（性能分原版 / 流畅 / 极限 / 自定义）。
- 玩法页只剩修正参数卡：鬼城、周期停电、电磁干扰等内置玩法都变成官方卡，和自己做的、别人分享的卡放在一起；
  每张卡右下角有分享、删除小图标，删掉的官方卡可以「找回官方卡片」。老版本开着的玩法升级后自动变成对应的卡。
- 新的「难度」页：怪物属性 / 出怪滑条回到公开版，按生化人 / 虫族 / 光能者分阵营的增强，默认全是原版。
- 联机房主说了算：带箱子上车、丢支援装备、补给背包自己用、自动定位任务位置、13 人房、分头行动都跟房主；
  房主只开单独版分屏，装了 HellBox 的客机也跟着分屏。房主开了你没有的修正参数卡，点卡片右下角图标就能导入。
- 联机页：Steam 上被你屏蔽的人进不了你的房；找房间时有他在的房间不显示。
- 每局自动录像（默认开，可在「关于」页关），只保留最近 100 局，更早的连同战绩自动删；上传回放给作者挪到「关于」页。
- 玩法热度排行（可选）：同意后，打完 5 分钟以上的一局匿名上传这局用的修正参数卡和人数，不传玩家名；「关于」页可随时开关。
  玩法页「更多修正参数」打开排行榜网站。
- 原版备份从 C 盘挪到游戏文件夹里的 hellbox_backup（第一次打开自动搬）。
- 全部界面补齐英文；修了一批闪退和联机问题。

【V1.10 改了什么】（和 V1.09 比）
- 关掉 HellBox 后，影响平衡的设置马上全部按原版：数据页（怪物属性、出怪、场上上限 / 破限、武器、战备、潜兵）、
  玩法页的修正参数 / 随机掉落 / 武装配置、选图「我独自升级」。再打开 HellBox 就恢复。已经生成的鬼城地图这一关不变。
  （以前关掉 HellBox 这些照样生效。）
- 选图新增「我独自升级」（只在单人报复地图生效，其他地图不生效）：
  · 从第几波开始：第一波直接就是第 N 波，杀怪数还是从 0 开始数。
  · 复活币：最后一条命也死了不算失败。场上的怪、地上的东西（枪、背包、弹药、补给舱）、放下的炮塔、地雷、载具等全部清掉，
    还没落下来的信标取消；杀怪数归 0、战备补满、原地复活，怪停 15 秒后从选的那一波重新开始。
  · 这一局只要出现第二个人，或者呼叫了救援信标，这一局就不再生效。
- 「功能」页：
  · 新增「战备输入优化」（默认关）：键盘输完战备后，最后按的方向键不会马上让潜兵走，按着不放先停 0.2 秒再走（和输任务指令一样）。
  · 新增「出生地优化」（默认关）：刷怪不用地图外和墙后面的位置；复活落点和墙、地图边至少隔 5 米，落到外面或太贴边就往里拉。
    怎么刷、刷几只照原版。
  · 解锁战线开着时，等级不够的难度也能打；修了选「进攻母星 / 保卫超级地球」报「开关太长了」。
  · 刷新星球：光标停在母星 / 保卫超级地球这类事件星上按刷新，只重抽这颗星；「全部刷新」也会重抽事件星。
- 「显示」页：
  · 新增「潜兵调亮」：加强本机潜兵盔甲的边缘反光，拖动条 5%～200%，游戏开着也能调，只影响自己的画面。
  · 「长名字不乱码」改名「名字不乱码」：名字里有游戏字体没有的字（生僻字、韩文等）时，头顶、状态栏、消息里这段改用聊天字体显示。
    删掉「名字加深色底」。
  · 撤离后名字不再留在屏幕上。
- 潜兵页：「等级」下面新增「经验冻结」：开着打完一局不加经验。帽子、衣服也能解锁（付费 DLC 不给）。
- 玩法页：试炼场「侦察兵」改成自带心肺加速器（体力不消耗），但自己受到的伤害 +50%；「超级地球支援」掉下来的战备带房主自己的升级。
- 「关于」页：新增「检查更新」，GitHub 上有新版时点「更新」自动下载、换上新版再打开，设置保留；鸣谢改版。
- K-ON!增强UI定制版：开着时自动关掉开发者模式，左边「数据」改叫「增强」，增强页多了「敌人可更密集」（三族都管）、
  「坦克出兵增强」+ 出兵频率、「增加坦克基数」、「班长和军团增强」（只管生化人）。都默认原版，关掉 HellBox 也回原版。
- 开发者模式：
  · 新增「多人」页：「8 人房间」开关（第 5～8 人也要开；有没开的人在时最多 4 人；装了 QoL 或 Dive Harder 时开不了）。
  · 新增「录制」页：自愿帮作者录对局训练潜兵 AI，只录游戏里的数字（位置、血量、按键），不录画面、声音、聊天和名字，不会自己上传。
  · 「出怪逻辑」的「载具 / 首领放兵」只在生化人显示、生效。
- 分屏：上下车时镜头不再被拉到队友那边。
- 指针页「黑边」开关位置修正。

【V1.09 改了什么】（和 V1.08 比）
- 修复游戏开着时改名、改角色设置报「打不开游戏进程」：写游戏内存漏传了进程句柄。
- 修复 HellBox 自己被打成 Medium 完整性级别、拿不到游戏写权限（目录被加了强制标签）。
- 设置文件改成直接写入，不再走临时文件换名。
- 文案：玩法页、昵称页描述改为「游戏运行时可修改」；「全队」改「共享」，「装了就有」改「客机需装」；
  「带箱子上车」「丢支援装备」「补给背包自己用」去掉「当客机时」那句；「先丢哪个」改「看手上：优先丢手持装备。」；
  数据页等待提示去掉括号说明。

【V1.08 改了什么】（和 V1.07 比）
- 玩法页：试炼场目标描述移进框里，hover 只留不能开的原因；修正参数补回军刀、鬼城排第一；条件文案按用户给的改。
- 用词：试验场改试炼场，赛博人改生化人，光能族改光能者。
- 修复保存设置时的权限问题：hop.txt、ghost-maps.txt、play.txt 等改成直接写入，失败时走 PowerShell 兜底。
- 修复窗口被强制置顶 / 抢焦点。

【V1.07 改了什么】（和 V1.06 比）
- 界面文字整体整理（感谢 Oct0pu5）：用词更统一、说明更短，卡片标题更简洁；「关于」鸣谢加「文本 Oct0pu5」。
  · 玩法页修正参数改名：超级地球支援（原随机掉落）、电磁干扰、命中补给、精确打击、侦察兵、以牙还牙、军刀；填弹惊喜改叫换弹惊喜。
  · 选「鬼城」环境时才显示无人机探照灯、战备信标更亮两行。
  · 底栏「完成」提示过 8 秒自动回到「就绪」。
- 房间名统一为「[HellBox] 名字」（不再写 [Hex]、玩法个数、炼狱）。
- 联机限制：带箱子上车、丢支援装备、补给背包自己用、自动定位任务位置、分屏这几项，
  当客机时只在房主也装了 HellBox（或开着分屏 CameraCTRL）的房间生效，进普通房间不生效；
  自己当房主、单机、本机多人照常用。

【V1.06 改了什么】（和 V1.05 比）
- 「功能」页「解锁其他战线」改成选一种：关 / 普通星区 / 进攻母星 / 保卫超级地球（再选是哪个种族打过来）。
  · 普通星区：和以前一样，没开放的战线也能选。
  · 进攻母星：三个种族的母星和那 5 关（难度 3～15）直接出来，不用等进攻事件。
  · 保卫超级地球：超级地球的防守关直接出来。
  · 这两种星球也能用刷新键重抽 5 关；报复关数量照样管。
  · 这些关只在自己游戏里打，结果不报给服务器，不算进银河战争；结算按普通任务算（没有事件的双倍经验）。
  · 游戏开着也能切，退出战役地图再进一次生效。

【V1.05 改了什么】（和 V1.04 比）
- 「功能」页「解锁其他战线」发布版也有了：没开放的战线也能选（还没出场的、已攻破的都算）。
- 「功能」页「过场加速」回来了（借鉴 QoL Mod）：结算、进关过场、星球扫描按 ×2～×5 快放，开着时跳过开游戏的片头。
  能和 QoL Mod 一起装。
- 「报复关数量」母星那 5 关也照设置来了（以前打到母星时这个设置不准）；难度 3 那关不会是报复关。
- 选图：游戏关着时点「开始」，现在是正常在线开游戏，进到飞船后自动开这张图（一个人直接进关，有队友就设为下一局）。
  以前这样开会进离线。
- 程序文件夹里少了一个套着的压缩包（_internal 里的 base_library.zip 改成散放的文件），HellBox.exe 右键属性能看到版本信息。
  目录和用法都没变。

【V1.04 改了什么】（和 V1.03 比）
- 房间名改短了，找房间列表里一眼能看懂：
  · 只开了自己用的功能：「[HellBox] 名字」。
  · 开了玩法、改了数据、带箱子上车或丢支援装备：「[Hex] 名字」。
  · 方括号里：鬼城写出来，其他玩法只写个数（「鬼城 +3」，没有鬼城就是「玩法 +2」）；
    敌人改得比原版难（敌人数量、场上上限、怪物属性任何一项超过原版）再写「炼狱」。
    例：[Hex · 鬼城 +3 · 炼狱] 小明的房间。「隐藏 HellBox 房间」筛选也认 [Hex]。
- 选地形改成点地图挑：点小地图，这一组所有不同的图一次列出来，点哪张换哪张。
  · 选图（开发者模式）：编号和「换一张图」去掉（报复关每个种族 + 环境只有两块场地，就只有两张）。
  · 玩法页「试炼场」：地形编号和「换一张」去掉，换成小地图。
  · 要开着游戏才能把图拼出来。
- 来自 Dive Harder 的两项改名「HUD 显示延迟」「自动定位任务位置」；装了 Dive Harder 时那几行写「此项已由 DH 提供」。
- 「关于」鸣谢里 Dive Harder 后面的括号说明、「Bug 修复」标题旁的说明去掉了。

【V1.03 改了什么】（和 V1.02 比）
- 能和 QoL Mod、Dive Harder 一起装：只有 HellBox、加 QoL、加 Dive Harder、三个都装都行，谁也不盖掉谁。
  先装后装都可以，换了组合 HellBox 自己发现、关游戏后自动重装。「恢复原版」只拿掉 HellBox 自己的东西，
  QoL 和 Dive Harder 的文件不动。
- 去掉了以前借鉴 QoL Mod 的功能（QoL 作者希望各自独立、能一起装）。想用这些功能，请装正版 QoL Mod。
  刷新星球、报复关数量、解锁战线、快捷语音这些 HellBox 自己做的照旧。
- 新加（来自 Dive Harder，作者 Oct0pu5 同意收录）：HUD 显示延迟、自动定位任务位置、
  好友列表自动刷新、配合 QoL 的两处修正。游戏里装着 Dive Harder 时，这几项交给它。
- 找房间的「筛选」里多一条「隐藏 HellBox 房间」，和游戏自带的筛选一样能开能关（默认不隐藏）。
- 「昵称」页：房间名可以选「[HellBox] 名字」还是「名字 [HellBox]」。
- 给人点赞：同一个人每周只能点一次（好友、路人都算）。

【V1.02 改了什么】（和 V1.01 比）
- 修好：开着「显示 → HUD 透明度」进任务就闪退；名字深色底现在跟着名字一起淡出。
- 去掉：战备信标落地时信标周围那个颜色奇怪、慢慢缩小的光圈。
- 玩法页：填弹惊喜改成「修正参数」里的一张卡片（排第一个）；新修正参数「副武器换成军刀」：手枪那一格换成军刀（装了才有）。
- 「关于」页加「源码」一行，点开就是 GitHub。
- HellBox 开源了（MIT 授权）：源码在 GitHub（github.com/BearKouber/HellBox），授权说明见 LICENSE.txt。
- 分屏不再需要单独的程序（CameraCTRL-bridge.exe），由 HellBox 自己装进游戏，效果不变。

【V1.01 改了什么】（和 V1.0 比）
- 新「显示」页（游戏开着也能改，下一秒生效）：
  · 军械库和百科显示真实数值和护甲、身上真的在生效的状态、被混乱打中时的操作反转提示、空降时显示每个人的配装。
  · 名字更好认（聊天字体、深色底、玩家列表、长名字不乱码）。
  · 潜兵一直有轮廓、HUD 透明度、镜头震动、电弧光束变细、界面缩放放大、PS 手柄图标、按键说话图标、
    装备预览不变形、藏起「按 A 加入」。
- 「功能」页新加：
  · 起身和终端改成长按 / 连按、手柄切枪互换、鼠标滚轮动作、建构连续装填、禁止本机再加人。
  · 重置解锁时连升级一起清。
  · 屏蔽的人进不了房（你找房间时，他们在的房间也不显示）、选房按任务 / 奖励筛选、好友列表显示房间名、
    推荐任务队友也看得到、中途加入多给选装备时间。
  · Bug 修复 7 项，每项单独开关：搬东西上车不闪退、任务物品卡高处拿回来、护送幸存者不卡死、空降聊天不错名、
    星球和排行榜不卡住、电弧枪充能不少算、跳过训练连教学对话一起跳。
- 「语音」页新加：快捷语音冷却、换弹语音别太吵。
- 「玩法 → 环境」新加两盏鬼城的灯（只在鬼城亮，亮度都能调，只有你自己电脑上看得到）：
  · 蜜蜂无人机光圈：叫下来蜜蜂型无人机时，你头顶一盏白光灯照亮脚边一圈，无人机来时慢慢亮、走时慢慢暗。
  · 战备信标更亮：落地亮起来的战备信标照得更亮更远，用完后慢慢暗回原样。
- 每个功能下面写了来源（来自 QoL Mod、来自 半糖（HalfSugar）等）。
- 装法改了：不再整份替换游戏文件，改成游戏文件旁边的补丁（contents 里的 xxxx.patch_0），游戏原文件保持原版，
  鬼城地图也不用再备份 1.3GB。以前装过 HellBox 的，打开新版（游戏要关着）会自动换成新装法：
  照备份把原文件换回原版再放补丁，45 张地图约一两分钟，换完再开游戏。
- 能和 Obsidian（Alomare 的 MOD 管理器）一起装：两边的补丁谁也不删谁；被 Enhanced Visuals 换过光照的地图，
  鬼城在那里是夜晚的样子。「功能」页顶上会写两边一起用时的说明。
- 「关于」页鸣谢加：QoL Mod 作者 SomeDogge。
- 注意：换成 V1.01 以后别再打开旧版 HellBox（它认不出新装法，会又把游戏文件整份换掉）。

【V1.0 的 2026-11-20 修复】
- 修好开着 HellBox 进丛林、雪地普通任务直接闪退到桌面（自己开或进别人房间都会）。
  原因是鬼城配色里引用了这两种地图没有的贴图，现在改用这张地图自己夜晚的贴图，鬼城照样有。
  打开新版 HellBox（游戏要关着）会自动把地图文件重换一遍，底栏显示「鬼城地图：几 / 45」，换完再开游戏。
- 在别人房间里时，我们改的数据（武器 / 战备 / 潜兵 / 怪物属性）在结算画面、飞船、出发界面也一律不生效
  （以前打完一局在结算画面就套回去了）。回到自己当房主照常生效。
- 打开「核心」时指针保持游戏原版（以前会自动变成绿色）；在「指针」页改过的照你的设置装，
  关掉「核心」再打开也会记得。

【V1.0 改了什么】（和 V1.0pre 发行抢先版比）
- 版本改成 V1.0 正式版。
- 「功能」页新加：
  · 补给背包自己用（来自 Lhgrzr）：背着补给背包时给自己补一次弹药，背包少一格，
    会做一下原本从背包拿弹药的动作（约 1 秒，这时收枪）。
    键盘按主键盘数字键（字母上面那排，4～9 可选，默认 5；小键盘不算）；手柄按住换弹键 0.6 秒（换弹照常换）。
    弹药满了、背包空了不扣次数；倒地、搬箱子、坐车、打字时不会触发。
  · 隐藏样本描边（来自 Lhgrzr）：地上样本外圈的发光轮廓不显示，样本照样看得见、捡得起，侦察装备标样本照常。
  · 聊天输入法防闪退（来自 HalfSugar，默认开）：原版换房间后第一次在聊天框用中文输入法打字可能直接闪退，开了就不会；
    关聊天时顺手清掉输入法残留，免得输入法卡住键盘。
  · 「过场加速」开着时，开游戏时的片头动画直接跳过（视频没法快放，只能跳）。
- 分屏时自己的镜头改成和原版单人一样跟随：镜头稍慢一拍跟上，并往你面朝 / 跑动的方向多看一点
  （以前是死锁在人头顶上，跟得太紧）；爆炸、空袭等的镜头震动也和原版一样有了。上下载具、复活的过渡和死后看队友照旧。
- 开发者模式的「训练」页改名「选图」，并且能多人玩了：
  · 在飞船上当房主点「开始」：一个人（或本机分屏）照旧直接进关。
  · 房间里有联机队友时变成「设为下一局」：照常走进出发舱出发就是这张图，队友不用装 HellBox，
    大家照常记经验和银河战争；打完回到飞船，原来的星球自动放回去，不会把这一关算成那颗星球的任务。
    想取消就在星图上选别的星球。和「玩法」页的试炼场「设为下一局」只能二选一，设选图时会自动取消那边的。
  · 战绩里的「原版训练 / 自定义训练」改叫「原版选图 / 自定义选图」。
- 「关于」页鸣谢：单开一行写 HalfSugar 的功能贡献（分屏、聊天输入法防闪退）；协助测试加 Kent、QiQi。

【V1.0pre 发行抢先版改了什么】（和 V0.99 比）
- 名字改成 V1.0pre（1.0 预览版），不再叫群友测试版。
- 分屏换成半糖（HalfSugar）的新版 CameraCTRL：
  · 新加「画面比例」：跟随游戏 / 16:9 / 16:10 / 4:3 / 5:4，只改自己的镜头，多出的地方留黑边，
    不改分辨率、不拉伸，也不改队友的画面范围。要先开「解除视角限制」。
  · 上坡下坡时镜头高度会平滑跟上（短暂踩高不会晃）。
  · 修了队友中途加入后房主的「解除位置限制」失效、人质走到避难所后还往门外走（作者说还要联机验证）。
- 出关回飞船进舱门偶尔闪退：加了保护（原版出发倒计时的空值报错）。
- 房间名只在内容变化时写、只在进舱门前写（关卡里不再改房间名）。
- 「潜兵」页（等级、武器解锁、披风）挪进开发者模式，平时看不到。
- 开发者模式「怪物属性」里，坦克的「投放单位」、刺钉虫触手、投掷物这些选怪 / 选弹的下拉框，
  现在只列这个种族自己的（一张图只加载一个种族，选别的种族会闪退）。以前存的块里如果有别的种族的，
  进游戏会自动跳过。它和「出怪逻辑」的「坦克屁股出兵」管同一件事：那边设了就以那边为准。
- 「关于」页加了作者、鸣谢名单、声明；借鉴别人的功能，在那个功能下面用小字写了来源。
- 发行抢先版新改的：
  · 选星球界面按刷新键，只刷新当前这个阵营，另外两个阵营不动（HellBox 里的「现在刷新」还是三个全刷）。
  · 刷新星球时「检测威胁」那段扫描动画的加速，之前没生效，修好了。
  · 鬼城：没装 HellBox 的人进鬼城房间不会再让房主闪退（他们看到的是正常光照）；开鬼城自动去掉挡视线的雾。
  · 队友关了「跟随房主的玩法」、自己换了装备时，房主的选装备界面会显示队友真正选的。
  · 「丢支援装备」可以选先丢武器还是先丢背包。
  · 随机掉落只能选你自己解锁了的战略配备，没解锁的灰掉，以前勾上的也不会掉。
  · 武装配置「固定」格的下拉框只显示你已解锁的；以前存下的没解锁的那格，游戏里当「自由」。
  · 机枪 Mk3 升级上那行「需要激光大炮 Mk2」的红字是原版就有的，不是 MOD 造成的，没改。
  · 游戏装了 Dive Harder 时，打开「核心」会直接说明 HellBox 不能和它一起用（以前弹的是一行乱码
    「分屏模块叠不进去」）。先卸载 Dive Harder，或在 Steam 里验证游戏文件完整性，再打开「核心」。
  · 鬼城的雾再修了一次：上一版只推远了起雾距离，这次把盖在整张图上的那层飘动的亮蓝灰尘也关了（照训练场鬼城的设置）。
  · 第一次打开「核心」快了很多（多核一起压缩），底栏显示「鬼城地图：几 / 45」。
    第一次打开会问要不要备份原版地图：备份（多占约 1.3GB、慢一些，以后在「关于」关掉「核心」一键恢复原版）
    或不备份（快很多，以后要恢复原版地图用 Steam「验证游戏文件完整性」）。已经备份过的不会再问。
  · 开着 MOD 进别人的房间（当客机）：数据修改（怪物、出怪、武器、战略配备、潜兵）全部不生效、按原版，回到自己的房间再套上；
    功能（丢装备、换弹不滑、加速等）照常。
  · 分屏还在调整，先挪进开发者模式：平时看不到「分屏」页，游戏里也不开分屏（设置保留，开开发者模式就照原来的来）。
  · 「训练」页（V1.0 改名「选图」）也挪进开发者模式。
  · 「关于 · 设置」里加了「K-ON!增强UI定制版」开关：开着时左边只有 功能 / 玩法 / 数据 / 指针 / 关于 五页
    （开着开发者模式也一样），只是界面变简单，已经设好的功能照常生效。
  · 加了闪退探针：游戏没正常退出（闪退）时，HellBox「日志」页会记下闪退前停在哪一步，报问题时一起发过来。

【怎么用】
1. 把整个文件夹解压到任意位置（桌面、D 盘都行），最好是一个新文件夹，别解压进旧版 HellBox 里面。
   不要放进 C:\Program Files，那里程序没法写文件。
2. 双击 HellBox.exe。右上角 CN / EN 切换中英文。
3. 第一次用：先关掉游戏，到左下角「关于」页打开「核心」开关（第一次要几分钟，机械硬盘更久）。
   装好后开游戏就生效。
   之后大部分设置游戏开着也能改。
4. 核心没开或者出了问题，右上角会出现红色提示，点它就能跳过去处理。
5. 开发者模式：在「关于」页的版本号上连点 10 次打开。打开后数据页能细改，左边多出「选图」「分屏」「潜兵」「日志」。

【第一次打开时 Windows 拦截】
程序没有付费的数字签名，Windows 可能弹出蓝色的「Windows 已保护你的电脑」。
点「更多信息」→「仍要运行」即可，之后不会再问。
如果杀毒软件误报，可以把 HellBox 文件夹加进信任 / 排除列表。

【显示「认不出游戏文件」】
说明游戏文件被别的 MOD 或其他版本的 HellBox 改过（QoL Mod、Dive Harder 不算，能一起用）。
到「关于」页，点「游戏文件认不出」那一行的「恢复原版」：有原版备份就直接换回；
没有就会让 Steam 检查修复游戏文件（一两分钟）。

【卸载】
1. 关游戏，在「关于」页把「核心」开关关掉（游戏恢复原版）。
2. 删掉 HellBox 文件夹。
   设置和原版备份在 %APPDATA%\Arrowhead\Helldivers\hellbox，也可以一起删。

【出问题了】
到「关于」页点「复制诊断信息」，反馈问题时直接粘贴。

【鸣谢】
- 外层 UI 设计：91
- 高难增强数据指导：吃大份
- 分屏：HalfSugar
- 协助测试：91、HalfSugar、吃大份、K-ON!、Kent、QiQi、Lhgrzr、Six、海之星
- 总体 UI 规划、代码设计：Claude
- QoL Mod：SomeDoggo
- Dive Harder：Oct0pu5
- 分屏来自 HalfSugar 的 CameraCTRL（经作者同意收录）；补给背包自己用、隐藏样本描边来自 Lhgrzr；
  HUD 显示延迟、自动定位任务位置、好友列表自动刷新、配合 QoL 的修正来自 Dive Harder（Oct0pu5，经作者同意收录，MIT 授权）。

【声明】
- HellBox 完全免费，按 MIT 授权开源，源码在 GitHub（github.com/BearKouber/HellBox）。如果你是花钱买到的，请找卖家退款。
- 可以自由修改、再发布，但请保留作者 07 的署名和授权说明（LICENSE.txt），并注明原发布页
  （https://hellbox.auroraascent.cyou）。
- 收录的别人的作品（比如分屏、半糖的优化功能、Dive Harder 的几项）归原作者，转发时请一并注明。
- 非官方 MOD，和游戏官方无关。用 MOD 有风险，出了问题可以用「关于」页的「恢复原版」。
- 用到的开源组件：Python、PySide6 / Qt（LGPL-3.0）、LuaJIT、Silkscreen 字体，授权说明见 LICENSE.txt。

【写在最后】
希望大家能在游戏里找到它本身的乐趣，也希望这个工具能让你玩得开心。
请不要滥用，不要影响别的玩家的体验。
—— 07

--------------------------------------------------------------

HellBox V1.19.9

Author: 07
Home page (new versions, changelog, feedback): https://www.nexusmods.com/helldivers/mods/63

A mod tool for HELLDIVERS (the first game): carry boxes into vehicles, commend friends, refresh planets,
retaliation mission count, Map Select (retaliation / big maps / boss fights), game modes (online Proving
Grounds, modifiers, loadout rules, Ghost Town), data edits (enemies / spawn logic), more displays, cursor color, quick
voice, mission stats and more (Map Select and split screen are in developer mode).

WHAT'S NEW IN V1.19.9 (since V1.10, including everything from 1.11 to 1.19.8)
- New layout: the left side is grouped into Before the mission (Map Select / Modes / Difficulty / Co-op), Always on
  (Mod / Visuals / Cursor) and Mine (Names / Helldivers / Results). The Core switch moved to the top bar. The old
  Features page is now "Mod"; Display and Performance are merged into "Visuals" (performance presets: Vanilla /
  Smooth / Extreme / Custom).
- The Modes page now only has modifier cards: Ghost Town, Blackouts, EMP and the other built-in modes are official
  cards next to your own and shared ones. Each card has share / delete icons; deleted official cards can be restored.
  Modes you had on in older versions are turned into the matching cards.
- New Difficulty page: enemy / spawn sliders are back in the public build, plus per-faction boosts for Cyborgs, Bugs
  and Illuminate. Defaults are vanilla.
- In co-op the host decides: carry into vehicles, drop support gear, own supply pack, auto-locate objectives, 13-player
  rooms and split play all follow the host. If the host only runs the standalone split-screen tool, HellBox guests
  follow it too. Modifier cards the host uses that you don't have can be imported with one click.
- Co-op page: people you blocked on Steam can't join your room, and rooms they are in are hidden from your room list.
- Every match is recorded (on by default, switch on the About page); only the latest 100 are kept, older ones are
  deleted together with their results. "Upload replays to the author" moved to the About page.
- Gameplay popularity board (optional): if you agree, after each match of 5 minutes or longer the modifier cards
  used and the player count are sent anonymously (no player names). Switch on the About page; "More modifiers" on
  the Modes page opens the board.
- Original-file backups moved from drive C to hellbox_backup in the game folder (moved automatically on first start).
- Full English for every page, plus a batch of crash and co-op fixes.

WHAT'S NEW IN V1.10 (since V1.07)
- Closing HellBox now turns balance-affecting settings back to vanilla right away: the Data page (enemies, spawns,
  enemy cap / no limit, weapons, stratagems, helldivers), modifiers / random drops / loadout rules on the Modes page,
  and Solo Leveling in Map Select. Opening HellBox again restores them. An already generated Ghost Town map stays.
- Map Select: new "Solo Leveling" card (only in solo Retaliation missions, no effect on other maps):
  * Start wave: the first wave is wave N; the kill count still starts at 0.
  * Revive coin: losing your last life doesn't fail the mission. Enemies, dropped items, placed turrets, mines,
    vehicles etc. are cleared, beacons still in the air are cancelled, the kill count resets, stratagems refill, you
    respawn in place, and enemies return from the chosen wave after 15 seconds.
  * Stops for the mission once a second player joins or a rescue beacon is called.
- Features page: "Better stratagem input" (off by default: the last arrow key of a keyboard stratagem waits 0.2 s
  before walking); "Better spawn spots" (off by default: no enemy spawns outside the map or behind walls, respawns land
  at least 5 m from walls and the map edge); unlocked fronts also lift the level requirement per difficulty; refresh
  works on event planets.
- Display page: "Brighter helldiver" (rim light on your own armor, 5% to 200%, live); "Names don't garble" draws
  characters the game font lacks with the chat font; names no longer stay on screen after extraction.
- Helldiver page: "Freeze XP"; hats and outfits can be unlocked (paid DLC excluded).
- Modes page: Scout gets a cardiac accelerator but takes 50% more damage; Super Earth Support drops carry the host's
  stratagem upgrades.
- About page: "Check for updates" downloads and installs a new GitHub release, keeping settings; credits reworked.
- K-ON! enhanced UI edition: extra options on the Enhance page (denser enemies, tank troop drops + frequency, more
  tanks, stronger squad leaders and legionnaires; cyborgs only). All vanilla by default.
- Developer mode: "Multiplayer" page with 8-player rooms; "Recording" page (opt-in, numbers only, nothing uploaded
  automatically); vehicle / boss troops in Spawn Logic only show for cyborgs.
- Split screen: the camera no longer jumps to a teammate when getting in or out of vehicles.

WHAT'S NEW IN V1.07 (since V1.06)
- Interface text cleaned up throughout (thanks to Oct0pu5): more consistent wording, shorter descriptions,
  simpler card headers; "Text: Oct0pu5" added to the credits.
  * Modifier names on the Modes page: Super Earth Support (was Random Drops), EM Interference, Ammo on Hit,
    Precision Strike, Scout, Eye for an Eye, Saber; Reload Surprise keeps its name.
  * The drone searchlight / brighter beacon rows only show when the Ghost Town environment is selected.
  * The "Done" message in the footer goes back to "Ready" after 8 seconds.
- Room names are always "[HellBox] name" now (no more [Hex], mode counts or Inferno).
- Guest restriction: carrying boxes into vehicles, dropping support gear, self-resupply, auto-locating objectives
  and split screen only work as a guest in rooms whose host also runs HellBox (or has CameraCTRL split screen on);
  they do nothing in other rooms. As host, solo or in local co-op they work as before.

WHAT'S NEW IN V1.06 (since V1.05)
- "Unlock other fronts" (Features page) is now a choice: Off / Normal sectors / Attack homeworld / Defend Super
  Earth (then pick which race is attacking).
  * Normal sectors: same as before, fronts that aren't open can be picked.
  * Attack homeworld: the homeworlds of all three races and their 5 missions (difficulty 3 to 15) appear right away,
    no need to wait for an attack event.
  * Defend Super Earth: the Super Earth defence missions appear right away.
  * These planets can be rerolled with the refresh key too; the retaliation mission count still applies.
  * These missions are only played in your own game. Results are not sent to the server and don't count toward the
    Galactic War; the results screen treats them as normal missions (no event double XP).
  * Can be switched while the game runs; leave and reopen the war map to apply.

WHAT'S NEW IN V1.05 (since V1.04)
- "Unlock other fronts" (Features page) is now in the public release: fronts that aren't open can be picked
  too (ones that haven't appeared yet and ones already lost).
- "Faster cutscenes" is back (Features page, based on QoL Mod): results, mission intros and planet scans play
  at x2 to x5, and the intro videos at game start are skipped. Works together with QoL Mod.
- "Retaliatory strikes" now also applies to the 5 homeworld missions (it wasn't reliable there before); the
  difficulty 3 one is never a strike.
- Map Select: clicking Start while the game is closed now starts the game online as usual, and the map opens by
  itself once you reach the ship (alone: straight in; with teammates: it becomes your next mission). Before, starting
  this way put you offline.
- One nested archive fewer in the program folder (_internal\base_library.zip is now loose files), and HellBox.exe
  shows version info in its file properties. Same folders, same use.

WHAT'S NEW IN V1.04 (since V1.03)
- Shorter room names that read at a glance in the room list:
  * Only features for yourself: "[HellBox] name".
  * Play modes, data changes, carrying boxes into vehicles or dropping support gear: "[Hex] name".
  * Inside the brackets: Ghost Town is written out, other modes only as a count ("Ghost Town +3", or "Modes +2"
    without Ghost Town); "Inferno" is added when enemies are harder than vanilla (enemy count, on-field cap or any
    enemy stat above vanilla). Example: [Hex · Ghost Town +3 · Inferno] Bob's room. The "Hide HellBox games" filter
    also recognises [Hex].
- Terrain is now picked by clicking the map: every different map of the current kind is listed, click one to use it.
  * Map Select (developer mode): the map number box and "New map" are gone (Retaliation has only two arenas per
    race + environment, so only two show).
  * Play page, Proving Grounds: the terrain number and "New" are replaced by a map.
  * The game has to be running to build the maps.
- The Dive Harder rows are now called "Ping on HUD" and "Auto-locate objectives"; with Dive Harder installed they
  say "Provided by Dive Harder".
- About: the bracketed note after Dive Harder in the credits and the note next to "Bug fixes" are gone.

WHAT'S NEW IN V1.03 (since V1.02)
- Works together with QoL Mod and Dive Harder: HellBox alone, with QoL, with Dive Harder, or all three. Install them in
  any order; HellBox notices a change and reinstalls itself after you close the game. "Restore vanilla" removes only
  HellBox's own files and never touches QoL or Dive Harder.
- Removed the features that were based on QoL Mod (its author prefers the mods to stay separate and work together).
  If you want them, install the real QoL Mod. HellBox's own features (refresh planets, retaliation mission count,
  unlock fronts, quick voice and so on) stay.
- New, from Dive Harder (included with the permission of its author, Oct0pu5): ping on HUD,
  auto-locate objectives, friends list auto-refresh, two fixes for QoL Mod. If Dive Harder is installed in
  the game, these are left to it.
- The room browser's Filters list has a new "Hide HellBox games" entry that works like the game's own filters
  (off by default).
- Names page: choose whether the room name reads "[HellBox] name" or "name [HellBox]".
- Commends: you can commend the same player only once per week (friends and strangers alike).

WHAT'S NEW IN V1.02 (since V1.01)
- Fixed: entering a mission with Display > HUD opacity on crashed the game. Name plates now fade with the name.
- Removed: the odd-coloured, shrinking ring around a stratagem beacon when the drop lands.
- Modes page: Reload Surprise is now a card in Modifiers (first one); new modifier "Saber Sidearm": your pistol slot
  gets a saber (HellBox players only).
- About page: new "Source code" row that opens GitHub.
- HellBox is now open source (MIT license): the source code is on GitHub (github.com/BearKouber/HellBox);
  see LICENSE.txt.
- Split screen no longer needs a separate program (CameraCTRL-bridge.exe); HellBox installs it into the game
  itself. It works the same.

WHAT'S NEW IN V1.01 (since V1.0)
- New Display page (can be changed while the game runs; applies within a second):
  * Real numbers in the armory and armor in the encyclopedia, statuses really active on you, a hint whether
    confusion really reversed your controls, everyone's loadout during the drop.
  * More readable names (chat font, dark plate, player list, no garbled long names).
  * Always-on helldiver outlines, HUD opacity, camera shake, thinner arc beams, larger UI scale, PlayStation icons,
    push-to-talk icon, undistorted loadout preview, hide "Press A to join".
- New on the Features page:
  * Hold or mash for getting up and terminals, swap controller weapon switch, mouse wheel actions, Constitution
    continuous reload, block extra local players.
  * Reset upgrades together with unlocks.
  * Keep blocked players out (and hide the rooms they are in when you look for rooms), filter rooms by mission /
    reward, room names in the friend list, mission suggestions visible to the team, more loadout time when joining.
  * 7 bug fixes, each with its own switch: no crash carrying items into vehicles, recover stuck mission items,
    no stuck survivor escort, correct chat names during drop, no planet / leaderboard lockup, full arc charge on
    release, skip tutorial dialogue with training.
- New on the Voice page: callout cooldown, quieter reload lines.
- Play > Environment: two Ghost Town lights (Ghost Town only, adjustable brightness, visible on your PC only):
  * Humblebee drone halo: while a Humblebee UAV drone is out, a white light above your head lights up the ground
    around you; it fades in as the drone arrives and out as it leaves.
  * Brighter stratagem beacons: landed, lit-up stratagem beacons glow brighter and reach further, fading back when used up.
- Each feature shows where it comes from (QoL Mod, HalfSugar, ...).
- New install method: HellBox no longer replaces whole game files. It adds patch files next to them (xxxx.patch_0 in
  contents), the original files stay vanilla, and the Ghost Town maps no longer need a 1.3 GB backup. If you had
  HellBox installed before, open the new one with the game closed: it switches over automatically (restores the
  original files from the backup, then adds the patches; about a minute or two for the 45 maps).
- Works alongside Obsidian (Alomare's mod manager): neither deletes the other's patches; on maps whose lighting
  Enhanced Visuals changed, Ghost Town looks like night. The Features page explains this when both are installed.
- Credits on About: SomeDogge (QoL Mod) added.
- Note: after switching to V1.01, don't open an older HellBox again (it doesn't know the new method and would replace
  the game files again).

V1.0 FIX 2026-11-20
- Fixed: with HellBox installed, Jungle and Snow normal missions crashed straight to desktop (hosting or joining).
  The Ghost Town lighting referenced textures those maps don't have; it now uses the map's own night textures,
  so Ghost Town still works. Open the new HellBox with the game closed: it re-patches the map files automatically
  (the bottom bar shows "Ghost Town maps: n / 45"); start the game after it finishes.
- In someone else's room your data edits (weapons / stratagems / helldivers / enemies) now stay off on the results
  screen, the ship and the launch screen too (they used to come back right after a mission). Hosting is unchanged.
- Turning on "Core" keeps the vanilla cursor (it used to turn green). Settings you saved on the Cursor page are
  installed as saved, and are remembered when you turn Core off and on again.

WHAT'S NEW IN V1.0 (since V1.0pre Early Access)
- This is the V1.0 release.
- New on the Features page:
  * Self-resupply from Resupply Pack (by Lhgrzr): while wearing a Resupply Pack, resupply yourself once and use one
    charge, with the original take-ammo-from-the-pack animation (about 1 s, weapon holstered). Keyboard: a top-row number key (4-9, default 5; not the numpad). Controller: hold Reload for 0.6 s (the
    reload still happens). No charge is used when your ammo is full or the pack is empty; doesn't trigger while
    downed, carrying, in a vehicle or typing.
  * Hide sample outlines (by Lhgrzr): the glowing outline around research samples on the ground is removed; samples
    stay visible and can be picked up, and scout gear still marks them.
  * Chat IME crash fix (by HalfSugar, on by default): in the original game, the first chat message typed with an IME
    (e.g. Chinese input) after changing rooms can crash the game; this prevents it. Leftover IME input is also
    cleared when chat closes, so the IME can't lock the keyboard.
  * With "Faster cutscenes" on, the intro video at game start is skipped (videos can't be sped up, only skipped).
- Split screen: your own camera now follows like the original single-player camera: it trails slightly and looks a bit
  ahead in the direction you face / run (before, it was locked right above you and felt too tight), and camera shake
  from explosions and strikes works like the original. Vehicle and
  respawn transitions and spectating teammates after death are unchanged.
- The developer-mode Training page is renamed Map Select, and now works with teammates:
  * On the ship as host, click Start: alone (or with local split screen) you still drop straight in.
  * With online teammates in the room it becomes "set as next mission": walk into a drop pod as usual and this map
    is what you drop into. Teammates don't need HellBox, and everyone earns XP and galactic war progress as normal.
    Back on the ship your original planet is restored, and this map never counts as one of that planet's missions.
    To cancel, pick another planet on the war table. It shares a slot with the Play page's Proving Grounds
    "next mission", so setting a map cancels that one.
  * In mission stats, "Vanilla / Custom training" is now "Vanilla / Custom Map Select".
- Credits on About: a separate line for HalfSugar's contributions (split screen, chat IME crash fix); Kent and QiQi
  added to testers.

WHAT WAS NEW IN V1.0pre EARLY ACCESS (since V0.99)
- Renamed to V1.0pre (1.0 preview); no longer a community test build.
- Split screen updated to HalfSugar's new CameraCTRL:
  * New "Aspect ratio": Game / 16:9 / 16:10 / 4:3 / 5:4. Changes only your own view, with black bars;
    no resolution change, no stretching, teammates' view area unchanged. Needs "Unlock camera" on.
  * The camera follows height changes smoothly on slopes (brief steps up don't make it shake).
  * Fixes for the host's "Unlock position" stopping after a teammate joins mid-mission, and hostages walking
    out of the shelter door (the author says these still need online testing).
- Added a guard for the occasional crash when entering the drop pod after returning to the ship
  (a vanilla countdown script error).
- The room name is only rewritten when it changes, and only before entering the drop pod.
- The Helldiver page (level, weapon unlocks, capes) moved into developer mode.
- Developer-mode enemy editor: the unit / projectile pickers (Tank dropped unit, Impaler tentacle,
  grenades / bombs) now only list the enemy's own faction (a map loads one faction; another faction's unit
  would crash the game). Old saved blocks with another faction's unit are skipped in game. "Troops from
  Tanks" in Spawn Logic controls the same thing and wins when set.
- About page: author, credits and notice. Features borrowed from others show their source under the feature.
- New in Early Access:
  * The refresh key on the planet screen now refreshes only the current faction; the other two stay as they
    are ("Refresh now" in HellBox still refreshes all three).
  * The speed-up for the "scanning for threats" animation when refreshing planets didn't work; fixed.
  * Ghost Town: players without HellBox can join a Ghost Town room without crashing the host (they see normal
    lighting); Ghost Town also removes the fog that blocked the view.
  * If a teammate turns off "Follow host" and changes gear, the host's loadout screen now shows
    what the teammate actually picked.
  * "Drop Support Gear" can be set to drop the weapon or the backpack first.
  * Random Drops can only use stratagems you have unlocked; locked ones are greyed out and never drop,
    even if they were ticked before.
  * The Fixed dropdowns in Loadout only list items you have unlocked; an old fixed slot holding something
    you haven't unlocked counts as Free in game.
  * The red "requires LAS-98 Mk2" text on the MG Mk3 upgrade is from the base game, not the mod; unchanged.
  * If Dive Harder is installed, turning on Core now says plainly that HellBox can't be used with it (before,
    it showed a garbled "Couldn't add the split module" error). Uninstall Dive Harder, or verify the game
    files in Steam, then turn on Core.
  * Ghost Town fog, second fix: last time only the fog distance was pushed back; this time the drifting
    bright-blue dust layer over the whole map is turned off too (same as Proving Grounds' Ghost Town).
  * Turning on Core the first time is much faster (multi-core compression), and the bottom bar shows
    "Ghost Town maps: N / 45". The first time, it asks whether to back up the original maps: Back up
    (about 1.3GB extra, a bit slower; later turning off Core on About restores vanilla in one click) or
    No backup (much faster; restore the original maps later with Steam's "Verify integrity of game files").
    If you already have the backup, it won't ask.
  * In someone else's room (as a guest), data changes (monsters, spawns, weapons, Stratagems, Helldiver) don't
    apply; everything is vanilla until you are back in your own room. Features (drop gear, no-slide reload,
    speed-ups...) still work.
  * Split screen is still being adjusted and moved to developer mode: the Split page is hidden and split screen
    stays off in game (your settings are kept; turning on developer mode brings them back).
  * The Training page (renamed Map Select in V1.0) also moved into developer mode.
  * New "K-ON! Enhanced UI" switch in About · Settings: when on, the left side only shows Features / Modes /
    Data / Cursor / About (even in developer mode). It only simplifies the window; your settings keep working.
  * Crash probe: if the game doesn't exit normally, the Log page in HellBox records the last steps before
    the crash. Please include it when reporting a problem.

HOW TO USE
1. Extract the whole folder anywhere (Desktop, D:\ ...), preferably a new folder, not inside an old HellBox.
   Not into C:\Program Files: HellBox needs to write files next to itself.
2. Run HellBox.exe. Switch language with CN / EN at the top right.
3. First time: close the game, open About (bottom left) and turn on "Core" (takes a few minutes the first
   time, longer on a hard disk).
   Start the game and it works. Most settings can be changed while the game runs.
4. If Core is off or something is wrong, a red button appears at the top right; click it.
5. Developer mode: click the version number on the About page 10 times (adds Map Select, Split, Helldiver and Log).

WINDOWS SMARTSCREEN
HellBox isn't code-signed, so Windows may show "Windows protected your PC".
Click "More info" -> "Run anyway". It only asks once.

"UNRECOGNIZED GAME FILES"
The game files were changed by another mod or another HellBox version (QoL Mod and Dive Harder are fine; they work together).
On the About page, click "Restore vanilla" in the "Unrecognized game files" row.

UNINSTALL
Close the game, turn Core off on the About page (the game goes back to vanilla), then delete the folder.
Settings and backups: %APPDATA%\Arrowhead\Helldivers\hellbox

PROBLEMS
On the About page click "Copy diagnostics" and paste it with your report.

CREDITS
Outer UI design: 91
Hard-mode data guidance: 吃大份
Split screen: HalfSugar
Testing: 91, HalfSugar, 吃大份, K-ON!, Kent, QiQi, Lhgrzr, Six, 海之星
Overall UI planning, code design: Claude
QoL Mod: SomeDoggo
Dive Harder: Oct0pu5
Split screen is HalfSugar's CameraCTRL (included with permission); Self-resupply and Hide sample outlines are by
Lhgrzr; ping on HUD, auto-locate objectives, friends list refresh and the QoL fixes are from Dive Harder (Oct0pu5, included
with permission, MIT license).

NOTICE
- HellBox is completely free and open source under the MIT license; the source code is on GitHub
  (github.com/BearKouber/HellBox). If you paid for it, ask the seller for a refund.
- You may modify and redistribute it. Keep the author credit (07) and the license notice (LICENSE.txt), and link
  the original release page (https://www.nexusmods.com/helldivers/mods/63).
- Work by others included in HellBox (such as split screen, HalfSugar's optimizations and the Dive Harder features) belongs to its authors;
  credit them too when sharing.
- This is an unofficial mod, not affiliated with the game's developers. Mods carry risk; if something goes
  wrong, use "Restore vanilla" on the About page.
- Open-source components: Python, PySide6 / Qt (LGPL-3.0), LuaJIT, Silkscreen font; see LICENSE.txt.

LAST WORDS
I hope everyone finds the fun the game itself has to offer, and that this tool makes your games more enjoyable.
Please don't abuse it, and don't spoil other players' experience.
-- 07
