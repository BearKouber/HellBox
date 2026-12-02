# 静默协议目标资格修复

## 问题和改动

原实现只在 `BetterGear` 包装的 `EnemyComponent.update_target` 调用期间，临时将本机候选的 `targetable` 设为 false，调用后马上恢复。该操作没有关闭玩家自身权威组件的目标资格，无法通过原生复制器让远端敌人持续忽略玩家；索敌调用之外的伤害仇恨路径仍可看到 true。

`BetterPerks` 现在在隐身期间对玩家的本机 `enemy_target.master` 调用原生 `disable` 命令。该命令同时写入 `targetable=false` 和 `dirty=true`，交由原生组件复制流程同步。只有拥有本机 master 的角色会被修改。现有烟雾索敌包装保留。

破隐、关闭功能、切换天赋或清理同一局状态时，恢复游戏最近请求的目标资格。隐身期间原生 enable/disable 的意图会被记录，避免无条件恢复 true 破坏乘载具或过场状态。换世界、替换 context 或失效单位直接丢弃旧记录，不写旧单位。

这修复的是目标选择与常规仇恨；不会撤销已发射弹丸、已开始的攻击、既有报警或因队友触发的行为。多人实际效果取决于权威角色端运行修复，以及网络字段送达。独立 Boss 攻击状态需要实战验证。

## 尚未改动的距离规则

当前规则为：玩家与敌人根节点在 XY 平面距离小于 2 米，持续 3 秒才破隐；离开则重置计时。此检测每次更新执行，没有要求玩家移动。

大型首领和敌方坦克的身体边缘靠近玩家，不一定意味着其中心进入 2 米。将规则改为身体/车体边缘距离会改变触发范围，待用户确认后处理。尚不能据此断言所有首领、坦克的现场问题只有这一个原因。

## 验证

在仓库根目录运行：

```powershell
.\tools\luajit-2.0\src\luajit.exe tools/mysterious_targeting_check.lua
.\tools\luajit-2.0\src\luajit.exe tools/mysterious_native_check.lua <enemy-target-20261031导出目录>
```

生命周期测试覆盖自身与队友隔离、重复更新、原生命令意图、破隐恢复、功能关闭、context 替换、无权威角色、换世界、初始禁用状态及失效单位。

原版字节码测试使用本机合法游戏资源导出的 `EnemyTargetComponent`、`EnemyComponent`、`EnemyUtility`，验证已有仇恨、新生成敌人、消音伤害、接近警报及破隐后重新索敌。游戏字节码不随仓库分发。引擎服务和目标字段复制使用模拟，不能替代真实联机验收。
