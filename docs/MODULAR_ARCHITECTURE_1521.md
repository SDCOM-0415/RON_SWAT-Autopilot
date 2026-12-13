# v1.5.21 — 模块化架构与维护约束

本次是**不主动改变游戏内战术决策策略**的结构性重构，基于 v1.5.20。目标：解除主脚本累积接近 Lua 5.4 每个函数 200 个活动局部变量的瓶颈、分离职责、移除不可达路径，并让 Vortex 包可复现。它不是原生 AI 行为变化或新游戏版本兼容证明。

## 加载与作用域

`Scripts/main.lua` 仅负责引导，按清单顺序对 `Scripts/modules/*.lua` 执行 `require("modules/模块名")`。模块文件返回一个 `function(state) ... end` 安装器，安装器内 `local _ENV = state`。所有模块共享一个**仅属于本 Mod 的 `state` 表**，读取未定义的标准 Lua/UE4SS API 时经 `__index = _G` 查询；正常模块私有赋值不会写入 `_G`。

这是一种过渡式依赖注入：原版大量跨函数、跨模式共享的变量及回调无需通过污染 `_G` 联通；后续可以逐步改为显式参数而不必再次全文件搬迁。**不能在模块外层随手声明与其他模块重名的独立 `local`，否则会遮蔽共享状态；配置参数统一写入 `config.lua` 的 `state`。**

使用斜杠形态 `require("modules/config")` 而非假设每个 UE4SS 构建都把点号正确转换成目录分隔符。UE4SS 4.0 的加载器与原生 Lua `package.path` 都可在各自的 `Scripts` 路径中解析这一写法。详细平台参照：[UE4SS 4.0 创建 Lua Mod](https://docs.ue4ss.com/v4.0.0/guides/creating-a-lua-mod.html)。

模块加载失败时必须让启动明确报错，不能悄悄退回已失效的单文件实现。安装或升级时应完整覆盖 `Scripts` 文件夹；切勿只复制新的 `main.lua` 而漏掉 `modules/`。

## 各模块职责（清单顺序即依赖初始化顺序）

| 模块 | 职责 |
| --- | --- |
| `config.lua` | Mod 元信息、F8、DEBUG、半径与超时阈值、全局模式会话状态、Sweep 配置 |
| `core.lua` | 日志、安全 UObject 有效性判断与游戏时钟 |
| `roles_captain.lua` | 红蓝队识别、队长手动命令监听／重定向／有界锁 |
| `hud_toast.lua` | 游戏 HUD Toast/Caption、F8 模式提示、游戏线程延迟与位置工具 |
| `entry.lua` | 初次选入口、SWAT 枚举、原生入场场景与初始移交 |
| `world_scanner.lua` | 报告／证物／上铐真实 Actor 扫描、计分与任务完成读数 |
| `routing_recovery.lua` | 失败归类、房门隔离与最近任务候选 |
| `aftermath.lua` | 局部安全区域善后、蓝队有限接力、疑似拥挤 |
| `routing_graph.lua` | 门可命令预检、实证穿门关系、前沿评分、远门选择 |
| `task_runner.lua` | 原生命令发出、状态反馈、任务阶段处理、红队任务选择 |
| `blue_guard.lua` | 蓝队自主任务、队长附近善后、队长保护与动态护航 |
| `scheduler.lua` | 独立红蓝队 Tick/看门狗、F8 状态机、关卡启动 |
| `damage_tracker.lua` | 低风险 HP 观测，危险原生伤害 Hook 保持关闭 |
| `init.lua` | 注册已有 Hook、F8 按键、被动监测与关卡启动回调 |

## 单一任务处理函数的拆分

旧版 `current_task_result` 混合门口接近、Actor 完成确认、跨门、破门恢复和超时。现在使用：

- `task_handle_approach`：队员到位、交战宽限、房门交互、重发与真实停滞。
- `task_handle_actor_progress`：真实报告／已约束／证物完成状态，及全局分数变化的保守处理。
- `task_handle_door_crossing`：荧光棒标记与队员真实跨过门平面。
- `task_handle_breach_traverse`：破门后已开门的有界穿越与 `SearchAndSecure` 兜底。
- `task_handle_timeout`：真实位移监测、超时重排与退避。
- `current_task_result`：短分派器，保持上述阶段的原顺序与 `nil/true/false` 返回语义。

没有新增 `GiveRestrainCommand` 等未经当前构建核验的原生 Hook，也没有放宽双人堆叠判定、修改已验证跨门标准或直接写人物死亡／报告／上铐状态。

## 移除死代码

- `watch_auto` 旧回退逻辑既在函数开头对 `ctx.auto_on` 直接返回，又在后面要求 `ctx.auto_on` 必须为真，内部重派分支实际不可达。移除此函数与无实际效果的定时调度；保留独立的红队 `watch_stall` 心跳/看门狗，避免产生第二条过期调度链。
- `blue_find_attacker_tracking_captain` 以及只由它使用的 `blue_suspect_still_threatening` 没有真实调用点。两者均移除，保留现用的 HP 变化驱动 `blue_protect_captain`。同时删除不再使用的原始 FallIn 计数与回退阈值。

## 测试、发布与限制

1. `python -m unittest discover -s tests -p 'test_*.py'`：原 30 项 + 7 项模块与打包回归。保留 162 项导航、28 项协同及善后测试的实际 Lua 5.4 函数模拟。
2. 每个模块及 `main.lua` 均分别使用 Lua 5.4 编译检查；另外**使用标准 Lua `require` 真正加载全部模块**，模拟 13 个原生 Hook 注册与 F8 四模式完整循环。此测试只模拟 UE4SS 接口，**不是游戏内运行验证**。
3. `python tools/package_vortex.py --output /path/to/zip`：输出 Vortex 可安装的 `ue4ss/Mods/CostMillion - SWAT Autopilot/` 路径，自动验证 CRC、模块齐全、包内字节与源码一致；不含第三方 `.pak`、DLL 或 Games Mechanics 资产。
4. 请不要只做原单文件的 `luac -p Scripts/main.lua` 就宣称通过；必须逐一加载并测试所有模块，否则入口本身只有少量代码，不具备独立业务校验价值。

**尚未验证**：在用户的 Windows + Ready or Not + UE4SS 4.0.0 + Changes in Game Mechanics 组合中共同实机启动、卸载与重新加载多个模块，以及各地图的原生执行表现。首次使用建议备份之前确认可用的 v1.5.20 安装包，完整部署 v1.5.21 后查看 `UE4SS.log` 中是否出现模块加载错误和原生任务异常。
