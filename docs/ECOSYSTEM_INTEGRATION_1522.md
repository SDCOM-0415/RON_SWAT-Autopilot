# v1.5.22 — 已上传 Mod 归档审查、独立整合与兼容边界

## 来源与资产原则

基于项目维护者提供的实际 ZIP 文件清单逐个检查压缩包内容；此项目不复制第三方 Lua/C++ 源码、游戏 PAK、DLL、UE4SS 主程序、FOMOD 安装资源或修改后的游戏资产。介绍中提到的能力，与 ZIP 内直接能审查的实现，严格区分。

本项目运行时显示作者 **SDCOM**，继续保留原作 **CostMillion** 与 [SWAT Autopilot #8900](https://www.nexusmods.com/readyornot/mods/8900) 的署名及贡献归属。对其他作者的参考和致谢不代表对方参与、认可或授权本项目重发其资源。

## 实际上传文件的适用性

| 项目及原作地址 | 压缩包实际内容 | 处理结果 |
| --- | --- | --- |
| [SWAT Unleashed #8753](https://www.nexusmods.com/readyornot/mods/8753) | UE4SS 4.0.0、两套 PAK、原生 DLL、部分 Lua、可选开发者命令 SDK | 借鉴其 *deferred command* 对新旧任务、失效对象与错误返回的分离思想；**没有复制 SDK 文件或接管其命令提供者**。当其声明的 API 全局存在时输出一次共存提示；不保证加载顺序能识别。 |
| [MissionObjectiveCounter](https://github.com/Nokama0/ReadyOrNot-MissionObjectiveCounter) | MIT 许可证、完整 UE4SS Lua 源码、反射实测说明、自动测试 | 独立实现低频、只读 `GetSuspectCount` / `GetCivilianCount` 诊断；完整核验 out 参数，未知为 `?`，不影响选门、上铐或清房判定。参考其线程安全教训，现有 `after()` 仍通过 `ExecuteInGameThread` 调度 UObject 读取。 |
| [Tactical Command Tablet #9242](https://www.nexusmods.com/readyornot/mods/9242) | 单 PAK、中文测试说明与更新验证报告，无可直接加载的业务 Lua | 参考“旧蓝队执行权限不应延续到新路线”“红蓝队前置依赖应明确”设计；未复制 Blueprint/PAK。未来可加任务世代状态机，但此版不重写调度行为。 |
| [SWAT Auto Clear / MapSweep #8950](https://www.nexusmods.com/readyornot/mods/8950) | 单个 PAK；不能据此宣称已经审计具体路径算法 | 已有可证实穿门记录、失败隔离继续保留。未凭空推断完整房间图，也未绕过陷阱检查新增未知原生命令。 |
| [SwatPathAround #8250](https://www.nexusmods.com/readyornot/mods/8250) | 带 UE4SS 分发包，其 Lua 配置 RVO/碰撞、避让与非常规解卡方案 | 不直接合并避让碰撞、传送或导航重算；与当前保守 `CROWDING_POSSIBLE` 分级恢复相比属于较高风险独立兼容测试项。 |
| [Optimized SWAT Entry Spacing #9641](https://www.nexusmods.com/readyornot/mods/9641) | Apache-2.0、简单初始化 Lua、原生 DLL、marker PAK；要求游戏 v1.6.1 | 记录跟进时机和双开门协同的设计价值，但不嵌入 DLL/PAK，不修改原生入场间距。 |
| [More SWAT Teammates Reworked #8844](https://www.nexusmods.com/readyornot/mods/8844) | 单 PAK，用户上传两个相同归档 | 保留 `world_scanner` 动态队员识别和至少 2 名就位的默认门槛，不把 PAK 作为代码依赖；大编制实际堆叠仍待实机测试。 |
| [RoN Black #9651](https://www.nexusmods.com/readyornot/mods/9651) / [源码项目](https://github.com/AXC000001/RoN-Black) | FOMOD 配置 + 多种**互斥选一**难度/碰撞/陷阱 PAK；本次上传包不含额外 UE4SS AI Plus 的源码 | 不混入碰撞、难度、伤害和自动逮捕 PAK，避免与 Changes in Game Mechanics 及 Autopilot 交战/任务规则重叠。 |
| [Ready or Not MO2 Plugin](https://github.com/AXC000001/Ready-or-Not-MO2-Plugin) | GPL-3.0 Python 安装管理插件、说明与配置 | 属于打包部署生态，不是运行时 AI；参考多 Mod 目录冲突识别，包内不集成 MO2 Python 文件。 |
| [Ability to Read（shirt）#4885](https://www.nexusmods.com/readyornot/mods/4885) | 服装替换 PAK；页面明确禁止未经授权使用/再分发素材 | 与 AI 调度无关，不集成，保留来源识别。 |

## 实现范围

### 1. 更可靠的原生指令反馈（`task_runner.lua`）

派发当前原生任务前，记录队员实际 `CurrentActivity` 标识；首次轮询不能再将派单前已存在的同一 `MoveTo`/`Search` 活动自动认定为新命令已出现。只有新活动标识、收到新活动事件或实际位移，才构成新的观察信号。此策略**不等于**原生请求 ID 验证，也不能证明命令最终完成；仍保持 18 秒宽限上限。仅使用现有只读属性访问，不新增 Hook。

### 2. 只读人员统计（`world_scanner.lua`）

在 RED 现有游戏线程调度中，每约 45 秒调用已文档化的 `ScoringManager:GetSuspectCount`、`GetCivilianCount`。使用 Lua 5.4 多 out 表传参，未返回全字段则拒绝声称读数为 0。新增日志：`[OBJECTIVE][PERSONNEL]`。可用于和日志里的报告、上铐、证物尾盘空转对照；不用于验证某个 Actor、区域已经清完。

### 3. 可选命令提供者的共存警告（`init.lua`）

若启动时存在 SWAT Unleashed SDK 对外声明的绑定名称，输出 `[COMPAT][SWAT_UNLEASHED]`。不调用第三方命令、不注入 SDK、不增加原生 Hook、不修改 Changes in Game Mechanics。绑定名称不可见不保证对方没安装。

### 4. 显示作者和安装目录迁移

`MOD_AUTHOR` 改为 **SDCOM**，原作者与来源完整保留。Vortex 安装根目录改为 `ue4ss/Mods/SDCOM - SWAT Autopilot`。升级时要**禁用并移除旧的 `CostMillion - SWAT Autopilot` 目录**，避免同一 Mod 两份都加载；也不要同时启用 SWAT Unleashed、RoN Black Plus、MapSweep 等的独立自主调度而不加测试。

## 授权与验证级别

本轮没有直接拷贝上述第三方项目的可版权保护的实现段落，亦没有打包别人的二进制/素材。上游某个项目是 MIT、Apache-2.0 或 GPL-3.0，不代表本项目的原始 CostMillion 内容因此获得那些许可证。未核实原作授权前，不自动发布公共二进制 Release。

测试覆盖原有 Lua 5.4 导航、任务协同、尸体善后场景、4 个新增 Python 测试、模块实际加载、F8 四模式与 ZIP 字节一致性。**所有行为新增点尚需《Ready or Not》真实游戏环境验证**，尤其是不同版本 UE4SS 的 `GetSuspectCount` 反射签名、SWAT Unleashed 加载顺序以及大编制队友行为。
