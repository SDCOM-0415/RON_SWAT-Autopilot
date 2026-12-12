# v1.5.16 — 队友 AI 路线记忆与原生命令反馈

本版在现有 **Ready or Not / UE4SS 4.0.0** 的 Lua 调度层，保守实现路线学习、命令执行信号和错误分类。没有修改游戏 NavMesh、Blueprint、队友敌我关系、交战 ROE 或 [Changes in Game Mechanics](CHANGES_IN_GAME_MECHANICS_COMPAT.md) 的资源。

## 已证实的穿门记录，而非虚构的房间地图

- `SWAT_AUTOPILOT_1516_GRAPH.record_crossing` **只在现有门平面跨越判定通过后**被调用；保存门 ID、从/到侧 `FrontThreat`/`BackThreat` 的坐标快照、队伍角色和时间。一个有效跨门只计入一次。
- `ctx.smart_route_graph.edges` 记录**观察到的门两侧穿越边**，`recent` 只保留最近 24 条。门两侧锚点是战术位置，不是游戏公开提供的 Room ID 或可靠 NavMesh 路径。
- `frontier_bonus` 只为红队的**未打开、无失败记录**的新候选门提供不超过 `260 UE` 的排序偏好。要求玩家队伍距离上一个真实穿门后的锚点不超过 1500 UE，候选侧距离该锚点不超过 1100 UE，两个位置均处于同一高度带，且记录仍在 180 秒内。
- 禁止根据两扇门距离近就生成可通行边；不能把该偏好当作物理可达证明，不能直接给远门发破门命令，也不能因为经过门平面就声称房间已清理。
- 失败冷却、`IsStackUpDisabled`、两人就位、门本身禁用等安全约束**仍然高于**这一非强制排序偏好。蓝队不会借用红队学习的路线偏好。

## 原生命令生命周期（观察，不是因果证明）

- 每个派单生成独立 `command_serial`，起始记录 `[CMD][SUBMITTED]`。通过已有 `OnActivityStarted` Hook 与 `CurrentActivity` 读取（**没有新增 Hook**），记录 `[CMD][ACTIVITY_OBSERVED]`；后者可能由原生 AI 或其他命令触发，**并不证明本次命令已被执行**。
- 通过真实队员 Actor 位置变化（75 UE 位移阈值）记录 `[CMD][MOTION_OBSERVED]`，不把走动直接当作对目标路线有效进展。
- 未观察到位移、但确实出现相关移动活动时，给初次原生接近门命令最多 18 秒的“等待寻路请求”窗口；超过期限才允许既有安全单次重发流程。**重发不会再次获得 18 秒宽限**，避免反复延长任务。战术动作的独立 29 秒上限保持不变。
- 在真实跨门时输出 `[CMD][CROSSED]`；失败、超时或不可交互则输出 `[CMD][ABORT]`，既不修改计分，也不伪造任何房间完成状态。

## 按实际现象分类恢复

| 分类 | 判据 | 恢复原则 |
| --- | --- | --- |
| `TACTICAL_BUSY` | 战术活动或原生门交互长期未结束 | 限定约 30 秒冷却，不计入已开门穿越失败次数，不覆盖交战/逮捕命令 |
| `STACK_DISABLED` | 原生门口堆叠点明确不可用 | 保留失败冷却及门前安全检查，不强制破门 |
| `INVALID_STATE` | 队伍身份/门/管理器失效或交互状态不可读 | 限定约 45 秒冷却，重新观察世界状态 |
| `NATIVE_REJECTED` | 原生破门接口报错 | 记录并退避，不假定 Lua 异常保护可兜住 C++ 崩溃 |
| `TRAVERSE_STALLED` | 已开门穿越加备用搜索持续不动或抵达 30 秒边界 | **仅该类**计入两次敞开门失败隔离；不认定房间已清理 |
| `PATH_NO_GAIN` | 持续移动但长时间没有有效接近目标 | 转移候选目标并延长失败门冷却 |
| `BREACH_STALLED` / `APPROACH_STALLED` | 破门后、门前接近确实停滞 | 有界退避并尝试其他合法候选 |
| `UNKNOWN` | 不能直接观察的状态 | 不推测为 NavMesh 不可达 |

## 可观测数据与测试

每 45 秒输出一次 `[NAV][HEALTH]`：`submitted` 是提交的房门移动任务数，`failed` 是显式失败次数，`real_crossings` 是通过门平面判定的已观察跨门数，`move_retries` 是成功提交的安全移动重试数。它们都不是已完成清房数。

运行：

```bash
python -m unittest discover -s tests -p 'test_*.py'
```

测试包含 Lua 5.4 语法加载、162 项提取当前真实 Lua 函数的模拟断言、与 Game Mechanics 共存约束检查。Lua 动态测试需要本地 `liblua5.4`，没有时自动跳过；正式发布前应在有 Lua 5.4 的环境下运行。

**实机回归仍需重点关注**：不同地图楼层距离、原生 AI 对 `MoveToActivity` 的延迟更新、手动命令与战术动作交叉、远端门错误寻路、动态蓝队护航，以及 Game Mechanics 同时运行时的异常行为。只有存在游戏引擎公开稳定 Room ID/连通关系或可靠 NavMesh 查询结果，才应升级为完整房间连通规划。
