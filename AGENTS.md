# AGENTS.md — RON SWAT Autopilot

本文件约束本仓库根目录及子目录内的 AI 编码助手、自动化 Agent 与贡献者。本约定参考 [WeTypeTouchBarBridge/AGENTS.md](https://github.com/SDCOM-0415/WeTypeTouchBarBridge/blob/main/AGENTS.md)，并针对 UE4SS Lua、游戏原生 AI 状态机和 SWAT Autopilot 的实际问题重新编写。修改前必须阅读 `README.md`、`CHANGELOG.md`、`Scripts/main.lua` 和本文件。始终以实际源码、对应版本 SDK 和实机日志为事实依据。

## 原始项目、归属与使用限制

- **原始 Mod**：[SWAT Autopilot — Nexus Mods #8900](https://www.nexusmods.com/readyornot/mods/8900)；Nexus 页面显示原始公开版本 **1.0**，上传者 **CostMillion**，上传日期 **2026-10-06**。入口头部保留原作 CostMillion 署名，运行时二次开发作者显示 SDCOM。
- 本仓库 `SDCOM-0415/RON_SWAT-Autopilot` 是基于该原始 Mod 的**后续修改、调试与历史归档仓库**，不得把全部原始代码归功于本仓库，也不得删除原作者署名。
- 原始作品的 Nexus 页面与本仓库不等同。未核实明确授权前，不自行附加 MIT、GPL 等许可证，不声称原作者授权无限制再分发；任何公开 Release、历史二进制、第三方资产再分发，先核实原作授权及平台规则。
- 不包含 Ready or Not 游戏原始 `.pak`、游戏 SDK 全量 dump、`.usmap`、第三方插件二进制、个人 Crash Dump 或未脱敏日志。
- 本项目是非官方的 Ready or Not UE4SS Lua 自动队友调度实验；当前主线 v1.5.21。用户日志环境使用 UE4SS 4.0.0（Git SHA `30afe5ff`）和游戏 UE 5.3.2；其他环境不能视作已验证。
- 文档、安装说明、诊断描述及变更日志优先使用**简体中文**；Lua 标识符沿用已有风格。

## 代码与历史结构

| 路径 | 职责 |
| --- | --- |
| `Scripts/main.lua` | **v1.5.21 起仅做 UE4SS require 模块引导**；不得把业务代码重新堆回入口 |
| `Scripts/modules/*.lua` | 14 个职责模块，私有共享状态与 UE4SS 回调，包含红蓝队调度和 DamageTracker |
| `Scripts/modules/config.lua` | DEBUG、F8 与所有半径、间隔、超时等调参配置 |
| `tools/package_vortex.py` | 生成 `SDCOM - SWAT Autopilot` 的 Vortex ZIP，并核查路径／CRC／源码一致性 |
| `enabled.txt` | UE4SS Mod 启用标记 |
| `git log -- Scripts/main.lua` | **唯一的历史源码记录机制**：每个版本独立 commit，对同一个文件逐次修改；包含 1.0 时期的两个调试阶段 |
| `README.md` | 长期稳定的项目介绍、功能、模式、安装、兼容性和授权说明；**不记录版本号、版本更新内容或版本专题，仅保留一个 CHANGELOG.md 入口** |
| `CHANGELOG.md` | 每版具体修复、日志佐证、参数变化、回归与验证状态 |
| `AGENTS.md` | 本工作约定 |
| `docs/CHANGES_IN_GAME_MECHANICS_COMPAT.md` | 第三方 Game Mechanics 兼容审查，不包含原始资产 |
| `tests/test_game_mechanics_compat.py` | 兼容性静态测试 |
| `docs/AI_ROUTING_1516.md` | 可证实门穿越的路线记忆、命令反馈、恢复分类与安全限制 |
| `tests/test_ai_behaviour_1516.py`、`tests/ai_1516_scenarios.lua.tpl` | 提取主线函数的 Lua 5.4 场景模拟与静态守护检查 |
| `docs/AI_OBJECTIVE_COORDINATION_1517.md` | 蓝队有限善后任务分流、任务完成读数、拥挤分类与回归约束 |
| `tests/test_ai_behaviour_1517.py` | 新增 28 项动态场景检查与高风险实现静态守护 |
| `docs/AI_AFTERMATH_1518.md` | v1.5.18 历史错误实现记录，不得作为当前顺序依据 |
| `docs/AI_AFTERMATH_1519.md` | 先报告后上铐的历史规则，尸体处理已被 v1.5.20 更正 |
| `tests/test_ai_aftermath_1519.py` | 先报告后上铐、缓存重验和多队列顺序回归 |
| `docs/AI_DOWNED_RESTRAINT_1520.md` | 已报告尸体与倒地人员的上铐规则和兼容性 |
| `tests/test_ai_downed_1520.py` | 尸体候选、派单、执行中死亡与安全边界回归 |
| `tests/test_ai_aftermath_1518.py` | 26 项动态 Lua 善后行为场景和静态守护检查 |
| `docs/MODULAR_ARCHITECTURE_1521.md` | require 模块边界、初始化次序、私有状态与测试说明 |
| `tests/test_modular_architecture_1521.py` | 各模块语法、加载、F8/Hook 及 Vortex ZIP 回归 |
| `tests/test_ecosystem_integration_1522.py` | 只读人员统计、旧活动误归因、作者与新包路径的 Lua 动态回归 |
| `docs/ECOSYSTEM_INTEGRATION_1522.md` | 用户提供的第三方 Mod 归档审查、兼容性与独立实现边界 |
| `tests/modular_source.py`、`tests/ue4ss_offline_smoke.lua` | 从实际模块读取代码供历史场景测试、模拟 UE4SS 启动 |

历史提交是从当时保存的版本包按顺序**重新导入**，本次 Git commit 的日期不是原版源码的最初开发日期。禁止伪造旧提交时间或将重新构建版本说成原作者原版发行包。**不要建立 `history/v*/main.lua`、`old/`、`versions/` 等冗余历史源码目录。v1.5.20 及更早可通过 `git show <commit-sha>:Scripts/main.lua` 查单文件历史；v1.5.21 起的业务修改应直接维护 `Scripts/modules/` 中对应职责文件及入口，并以独立 Git commit 归档。**

## 四模式的已约定行为

1. **模式①默认**：红队自主完成全图探索、上报、搜证，**无视向金队/红队发送的队长手动命令**；蓝队保护队长、动态跟随、接收队长指令，完成后回到护航及附近善后。金队/红队指令向蓝队的重定向仅限已验证可安全修改的接口，失败必须留日志。蓝队的原地待命与持续警戒等持续命令最多约 **30 秒**后回到护航。
2. **模式②全队自动、队长优先**：两队自动执行任务，但人工队长命令有优先级；手动锁须可根据活动完成或安全超时恢复，绝不能永久锁死。
3. **模式③完全自主**：允许红蓝队自主推进、上报与搜证，保留原版游戏原生交战规则和投降判定。
4. **模式④关闭**：停止自动调度；注意 F8 关闭**并不保证已注销所有 UE4SS 原生 Hook**。
5. F8 四模式与原生 HUD/Toast 提示是交互基线；未经要求不得删去或改成日志独占。

## 自动任务优先级和 AI 安全边界

- 已确认可以安全报告的嫌疑人、平民或人质与可处理的证物，优先于无意义的选门循环；没有已知安全目标时再清房搜索。**蓝队的队长安全**始终高于蓝队正在进行的善后。
- 处理攻击队长的嫌疑人必须遵守原版 AI 的交战及投降规则。不得使用 `Kill()`、直接修改敌人生命值、强制攻击正在投降的人来伪装 SWAT 交战能力。
- `GiveMoveCommand` / `GiveBreachAndClearCommand` / `GiveSearchAndSecureCommand` 的调用不报错仅说明**已提交**，不等于队员执行、房间清完、证物已收或报告完成。
- 区分“派单成功 / 队员移动 / 到达指定侧 / 房门打开 / 穿门 / Actor 属性改变 / 全局计分变化”。不能用后一阶段的推测伪造已完成标记。
- 红蓝队任务、优先级、冷却和人工命令锁独立。蓝队护航、队长位置移动或证物计分不能令红队调度永久阻塞。
- 蓝队护航优先持续 `GiveFallInCommand`；`GiveCoverAreaCommand` 是**定点警戒**，不能在队长移动时屏蔽全部跟随调度。

## 红队规划与避免无效等待

- 允许全图候选门、跨楼层任务，但**全图选门不等于对远门直接破门**。优先选择可执行的前沿目标；远目标分阶段移动、确认到位后再操作门。
- 通过对应游戏构建 SDK/反射检查门可交互性、当前侧允许队伍下令、是否禁用自动清房及已打开/锁定状态。不要对未知对象假定可用。
- 尽可能在**派单前**剔除已知不能堆叠的门；但门的标志位不是 NavMesh 可达性的证明。
- 每名红队成员的位移、任务距离和近期活动单独监测；两人的**平均位置不足以判断是否有人卡住**。已经持续移动的队伍不要被固定短超时误杀；无位移应尽快调整目标。
- 连续失败的门应有独立失败计数、递增冷却与其他候选优先级，防止 `Door42 ↔ Door49` 之类的两门 livelock。不得通过高频重复原生破门命令来制造“有进度”。
- 已开门的 `FrontThreat`/`BackThreat` 是战术点而非 NavMesh 保证。可一次性使用向房内延伸的目标或 `GiveSearchAndSecureCommand` 兜底；同一已开门两次真实穿越失败，可在当前任务中排除重选，但**不能标记已访问、已清房或任务完成**。
- 对 `CurrentActivity` 中的交战、掩护、逮捕等战术任务给予有界静止宽限，`MoveTo` 活动本身不足以证明有进展，且任何宽限都不能无限锁住调度。
- 门前后目标点可能只隔很短距离，不能仅依靠离后侧点小于 600 游戏单位判断已穿门；需验证队员**真实跨过门的方向平面**。即使已穿门仍不是“房间已清理”。
- 全局证物分数变化不能归因到当前红队；全局任务已完成可释放无效待命，却不能错误地标记特定 Actor 为已收集。
- 所有阶段都要有状态终点、重试/退避、无法规划时的明确日志。若没有安全目标，报告 `NO_ROUTE` / `RED_BLOCKED`，不得假装自动清图正常。

## Changes in Game Mechanics 兼容性边界

- 修改涉及阵营/队伍识别、评分、人物上报、证物、任务目标、伤害、房门与爆炸物时，必须阅读 [兼容性审查](docs/CHANGES_IN_GAME_MECHANICS_COMPAT.md)。
- 原作者未授权重传；不得上传、复制、捆绑、改写第三方 .uasset、.uexp、Pak、DataTable 或私有 Blueprint。
- 禁止写入 SquadLeader、bSquadLeader、SetTeam、KnownEnemies 等阵营、敌友识别或叛变状态；禁止修改评分组和目标完成标志。
- 具体可报告人员和可收集物品的 Actor 状态优先于全局报告/证物剩余评分；未知目标的广域搜索保留正数剩余分数条件。
- 修改上述逻辑必须通过 `python -m unittest discover -s tests -p 'test_*.py'` 和 Lua 语法检查。静态检查不等于双 Mod 同局实机验证。

## 队友 AI 路线记忆与原生命令反馈（v1.5.16）

- 详细约束见 [AI 路线记忆与命令反馈](docs/AI_ROUTING_1516.md)。只由真实通过门平面方向判定的记录维护可观测穿越边；禁止从房门坐标相邻、全局分数、命令提交成功猜测房间连通、NavMesh 可通或已清房。
- 原生 MoveTo/Search/Breach 的活动信号是**观察到有类似活动**，未核实原生请求 ID 前不能归因到刚发出的脚本命令；实际位移和跨门要独立验证。
- 任何寻路、堆叠或战术宽限必须有硬上限。移动重试只允许一次，且不能在二次重试上叠加新的 18 秒 in-flight 宽限。
- 交战/掩护/逮捕的超时不计入已开门“真实穿越失败”次数；只有可观察到的穿越停滞才可触发两次失败隔离。未知状态统一标记 `UNKNOWN`，不能断言 NavMesh 不可达。
- 每次涉及选门/任务反馈/失败分类的改动，运行 `python -m unittest discover -s tests -p 'test_*.py'`，并确保 Lua 5.4 动态场景没有被跳过；保持 Game Mechanics 兼容测试通过。

## v1.5.17 目标完成与蓝队分流要求

- 必须阅读 [任务完成与协同说明](docs/AI_OBJECTIVE_COORDINATION_1517.md)。仅 `GetObjectiveCompletionStatus` 返回有效的非零总目标、全部完成、零失败，且稳定观察至少 8 秒且不存在已知安全善后对象时，才允许停止**新的**红队房门派单。不能凭 report/evidence 计数已满、全局分数为零、单次接口调用成功就认定完成任务。
- 默认模式把队长附近安全可报告/可收集 Actor 优先留给蓝队时，必须有 15 秒内可退出的期限；蓝队受队长人工指令控制、保护队长、当前任务未完成、队伍身份缺失等情况下不得强制分流。
- 两人近距离静止只可标记为 `CROWDING_POSSIBLE`，不能推断实际碰撞或 NavMesh 不可达；不能制造未经验证的侧移目标，不能增加未经核对的原生导航函数和碰撞 PAK。
- 修改前后运行 Lua 5.4 全文件加载、162+28 项动态状态机检查、Game Mechanics 兼容测试；不复制 SWAT Unleashed、RoN Black 或 MissionObjectiveCounter 的源码、资源或游戏资产。

## v1.5.18 清房与善后流程要求（历史版本，已由 v1.5.19 更正）

- **历史错误（仅供追溯，不得继续采用）**：v1.5.18 曾按“上铐 → 报告”实现；已由 v1.5.19 的“先报告再上铐”规则覆盖。具体原生 AI 动作仍由游戏决定，Lua 仅选择优先目标；任何未确认完成的任务不可标记成功。
- 哪个阵营或角色击毙嫌疑人不是收集证物的条件。不得复活曾经导致崩溃的 `KilledBy` / `DamageCauser` 查询或新增危险伤害 Hook。
- 局部善后必须先确认没有**已观察到**的未被控制嫌疑人；没有观察到威胁也不等于整个房间已清。上铐／报告候选未处理完或正在冷却，不得立即跳过它们去捡证物。
- 附近已知任务必须有独立 Actor 状态确认、定时重新扫描和可退出的等待，不能把全局评分、路径距离或原生命令提交当成完成证明。
- 保持模式①的蓝队保护队长及人工命令优先，红队自主推进；模式②／③两队独立，模式④关闭。与 Changes in Game Mechanics 共存，不更改第三方阵营、目标和评分。
- 参见 [v1.5.18 区域善后说明](docs/AI_AFTERMATH_1518.md)，修改此路径必须运行全部测试与 Lua 5.4 语法加载。

## v1.5.19 上报先于上铐的规则（尸体处理已由 v1.5.20 更正）

- 以 [v1.5.19 善后顺序与验证约束](docs/AI_AFTERMATH_1519.md) 为准。v1.5.18 的“先上铐后报告”是历史错误，不得重新引入；**清房排除威胁 → 报告 → 上铐／人员控制 → 收集证物**。
- 已确认安全但未报告的 Actor 必须先进入报告候选；只有报告状态为 true、尚未上铐且已死亡／失能／明确投降，才可创建并派发上铐任务。**死亡不是排除条件。**
- `scan_world`、局部 `pick`、红蓝队与 GOLD 回退必须保持报告先于上铐。派单前重新验证：报告状态为 nil/false、人员仍有威胁或已上铐时拒绝；**已报告死亡人员应允许上铐**。
- 在报告/上铐未完成时，不能因为某个目标处于冷却就直接把证物提到前面；等待仍须有时限，避免永久停滞。
- 调度器只能控制原生命令的目标和先后，不能把 `GiveSearchAndSecureCommand` 被接受等同于原生 AI 已实际报告或上铐；不能直接写 `bIsReported`、`bIsArrested`、游戏任务分数或第三方 Game Mechanics 阵营状态。
- 修改该路径必须跑完整 Lua 5.4 语法、原有 162+28+26 动态断言、v1.5.19 的额外派单回归，以及全部 Python 单测。

## v1.5.20 尸体及失能人员上铐强制要求

- 游戏支持先报告，再给死亡、倒地或假死 AI 上铐。**绝不能再凭 `bIsDead` 直接排除上铐**；死亡和已约束是独立的 Actor 状态。
- 正确的优先级是排除威胁 → 报告 → 上铐（包括死亡、失能与投降人员）→ 收集证物。报告未确认或目标仍有威胁时不得主动越级上铐。
- 死亡发生在上铐任务中途也不能直接取消；完成仍需已约束标记，不能把原生命令提交当作完成。
- 不新增未经核实的原生 Hook、私有 Blueprint 或队伍阵营写入；必须运行 1518、1519、1520 善后测试以及全套 Lua 5.4 和 Game Mechanics 回归。
- 详见 [v1.5.20 机制说明](docs/AI_DOWNED_RESTRAINT_1520.md)。

## v1.5.21 模块化与 Lua 局部变量上限

- **必须阅读** [v1.5.21 模块架构说明](docs/MODULAR_ARCHITECTURE_1521.md)。`Scripts/main.lua` 只做顺序 `require("modules/name")` 和状态环境引导；不要重新复制数千行旧版源码，单 Lua chunk 的活动局部变量上限为 200。
- `Scripts/modules/config.lua` 管理键位、DEBUG 和各类可调参数。新增状态／函数需要明确所属模块，避免跨模块隐式创建同名私有字段。
- 所有模块导出 `function(state)`，在其内部用 `local _ENV = state` 绑定单一 Mod 私有上下文；共享数据不依赖覆盖 `_G`。需要标准 Lua 与 UE4SS API 时由 `state` 的 `__index=_G` 安全查找。
- 模块初始化顺序必须考虑回调依赖；全模块 `require` 完成前，禁止执行原生队伍命令。无法加载任一模块须显式报错，不能悄然跳过。
- 旧的 `watch_auto` FallIn 回退链和未使用的 BLUE attacker tracking 已移除，不应恢复为与红队看门狗并行的隐形第二调度器。
- 对 `task_handle_approach`、`task_handle_actor_progress`、`task_handle_door_crossing`、`task_handle_breach_traverse` 和 `task_handle_timeout` 的修改须保持原生安全门槛、真正跨门检查、返回值与超时上限。
- 必须运行 `python -m unittest discover -s tests -p 'test_*.py'`；其模块实际加载检查、Lua 5.4 各文件语法测试、原有 162+28 动态场景及 Game Mechanics 回归均不可跳过。用 `python tools/package_vortex.py --output ...` 生成完整模块包。

## 二次开发署名与第三方研究（v1.5.22）

- 维护者显示名称为 **SDCOM**，配置项 `MOD_AUTHOR` 和新 Vortex 安装目录一致；原始作者 **CostMillion** 的原作署名与 Nexus #8900 链接**必须保留**。不得借更名把原作者贡献声称为 SDCOM 独创。
- README 的「感谢与致敬」列真实原作与技术参考链接，只属于**长期稳定的归属信息**，不得写版本修复记录；版本更新仅放 `CHANGELOG.md`。
- 使用第三方 Mod 的公开说明、用户提供包内文档研究设计，不直接复制其代码、PAK、DLL、UE4SS 主程序或受限制游戏资产。MIT/Apache/GPL 的许可不自动覆盖本项目原作。
- `[OBJECTIVE][PERSONNEL]` 的嫌疑人／平民计数仅为只读诊断，某个字段无法读取必须当作未知，不可变成零或据此确认房间安全。
- 新命令的活动反馈应排除派单前已经存在的同一 `CurrentActivity`，不得将旧活动冒充新原生命令的执行证明；只有实际移动和目标状态验证才有更高可信度。
- `SWATUnleashedRefV1` / `SWATUnleashedOrderV1` 仅用于可选共存提示，不在未经专门验证的情况下自动把 Autopilot 命令转给其他 Mod。
- 对照说明及测试：[上传 Mod 审查与独立整合](docs/ECOSYSTEM_INTEGRATION_1522.md)。

## UE4SS Hook、UObject 与崩溃风险

1. **`:get()` 仅用于确认为 Hook 参数的封装类型**。普通 `obj.Field` 属性值与原生函数返回的 UObject 不得无条件传入 `dt_unwrap` 或调用 `:get()`。历史版本曾在 DamageTracker 的 `KilledBy` / `IncapacitatedBy` 查询中触发 C++ 访问冲突。
2. `pcall`/`xpcall` 不能兜住 UE4SS.dll / 游戏 C++ 层的非法指针。避免复用已失效 UObject、在未加载区域频繁调用原生指令以及猜测 Hook 函数参数类型。
3. 未验证的原生伤害 Hook 和 `KilledBy`、`IncapacitatedBy` 高频轮询默认关闭；不要因需要攻击者名而恢复危险路径。允许 HP-only 监测与 `attacker=unknown`。
4. Hook 注册、注销、重定向与参数 `:set()` 必须核对同一游戏构建的函数签名；不把静态 Lua 语法成功当成原生调用安全。
5. 定时器必须**先安排下一轮再处理本轮**，本轮通过 Lua 异常隔离；使用心跳和看门狗恢复死掉的红队循环，且不能重复启动多条并发调度链。
6. 调试原生崩溃时在必要接口前后打 `[NATIVE_BEGIN]` / `[NATIVE_END]`，但未经符号还原不能仅以时间相关性断言崩溃唯一根因。

## 修改、检查和交付

- 改动先对应实际问题与相关代码路径，优先最小可验证修复，不为让派单日志更密集而取消合法安全门槛。
- 先读取当局 `UE4SS.log`，核实**Mod 版本、F8 模式、任务 ID、调度心跳、派单对象、派单至释放耗时、原生调用 BEGIN/END、错误与各队员位移**；跨任务日志须切分，不能混用不同局状态。
- Lua 静态检查：`luac -p Scripts/main.lua`（与项目目标 Lua 5.4 对齐）。对改动覆盖模式①～④、金队重定向、持久命令 30 秒恢复、单队员停滞/两人持续移动、门开关、失败退避、任务计分、异常后调度自恢复等模拟回归。
- Vortex 包目标结构：`ue4ss/Mods/SDCOM - SWAT Autopilot/` 下的 `enabled.txt`、`Scripts/main.lua` **及全部 `Scripts/modules/*.lua`**。升级必须禁用并移除旧的 `CostMillion - SWAT Autopilot` Mod 目录，避免双启动。检查 ZIP CRC、各个模块是否齐全及与仓库逐字节一致，不能继续交付只有入口脚本的旧版 ZIP。
- **严格区分验证层级**：Lua 语法检查、模拟测试、CI、Ready or Not 实机测试、跨版本实机测试。不得把“已通过语法/模拟”写成“彻底修复原生崩溃”“已实机验证”。
- 未经用户明确要求不要新增外部联网、遥测、日志自动上传、修改游戏二进制、反作弊绕过或第三方插件依赖。
- 不要将未经脱敏的用户日志、崩溃转储、路径、IP、设备标识提交公开仓库。

## Git 历史、版本与发布

- `main` 只保存当前版本的 UE4SS 入口和模块源码；旧版本通过 Git commit 历史查阅，**不在工作树中保存版本副本**。v1.5.20 及更早的单文件源码仍可从历史的 `Scripts/main.lua` 恢复。未经所有者明确许可，不强推、不重写已有提交或移动已经发布的 Tag。
- 每次修复独立 commit，直接更新对应 `Scripts/modules/*.lua`（需要时调整入口）；提交说明对应实际改动；`CHANGELOG.md` 同步记录问题、解决方案、测试证据及限制；**正常版本更新不得修改 README 记录版本变化，只有常驻使用说明本身失效时才允许修改 README**。对比历史使用 `git diff <old> <new> -- Scripts/main.lua`，回看版本使用 `git show <sha>:Scripts/main.lua`，不要复制 Lua 文件充当版本管理。
- 更新版本号时同步 `Scripts/main.lua` 引导版本与 `Scripts/modules/config.lua` 的 MOD_VERSION、`CHANGELOG.md` 和构建/发布文件名；**README.md 不放版本号，不随版本更新；只保留一处 CHANGELOG.md 入口**，不允许只重命名 ZIP。
- 发布和再分发前核查 Nexus 原作者的具体许可条件；**GitHub 公开可读不等于代码自动以开源许可证授权**。
- 当前项目未经所有者决定不自行添加 `LICENSE`、自动发布 Release 或开放无约束再分发承诺。

## 给后续 AI Agent 的特别提示

本项目曾多次出现：红队调度仍活着但两门反复重试、静态护航队不再随队长移动、Lua 错误导致调度链消失、UObject 属性误解包造成原生崩溃。**正确性比频繁派单更重要。** 如果无法完成实际任务，必须说明对象状态和原生 AI 的真实限制，不要伪造成功、忽视投降状态或声称没有实机复测的变更已彻底修复。
